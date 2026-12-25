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
TOOLS='awk basename bash cat chmod cmp cp cut dash date dd dirname env git grep head ln ls mkdir mkfifo mktemp mv od paste readlink rm sed sh sleep sort ssh-keygen stty tail tee touch tr true uname wc zsh'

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
    fake id 'case "$*" in -u) echo 0;; -un) echo me;; "-gn "*) echo grp;; *) [ "$1" != nobody2 ];; esac'
    fake getent 'if [ "$*" = passwd ]; then for u in root me ubuntu; do echo "$u:x:1000:1000::$TD/root/home/$u:/bin/sh"; done; elif [ "$1" = passwd ]; then echo "$2:x:1:1::$TD/root/home/$2:/bin/sh"; else echo "$2:x:9:"; fi'
    fake sshd "exec $SSHD"' "$@" -f "$TD/root/etc/ssh/sshd_config"'
    fake install 'a=(); while [ $# -gt 0 ]; do case $1 in -o|-g) shift 2;; -D) shift;; *) a+=("$1"); shift;; esac; done; exec '"$INSTALL"' "${a[@]}"'
    fake systemctl 'echo "systemctl $*" >> "$TD/calls"; case "$*" in "is-enabled --quiet ssh.socket") [ -f "$TD/flag.socket" ];; esac'
    fake ss '[ -f "$TD/flag.dead" ] || echo LISTEN'
    # A short real sleep, not ":": the scripts wait a second for a free state-file name, and a
    # no-op sleep turns that wait into a spin that starts a "date" process per round.
    fake sleep 'exec '"$SLEEP"' 0.25'
    fake ip 'case "$*" in "route show default") echo "default via 1.1.1.1 dev eth0@if5 proto dhcp";; "-br addr show") printf "lo UNKNOWN 127.0.0.1/8\neth0@if5 UP 10.0.0.5/24\neth1 UP 10.0.1.5/24\n"; [ ! -f "$TD/flag.ts" ] || echo "tailscale0 UNKNOWN 100.64.0.1/32";; *"type bridge") printf "3: vmbr0: <UP> mtu\n4: vmbr1: <UP> mtu\n9: fwbr100i0: <UP> mtu\n";; *tailscale0) [ -f "$TD/flag.ts" ];; *nope*) exit 1;; esac'
    fake runuser 'echo "runuser $*" >> "$TD/calls"; cat >/dev/null'
    fake visudo ':'; fake passwd 'echo "$2 P x"'
    fake pro 'echo "pro $*" >> "$TD/calls"'
    fake timedatectl 'echo "timedatectl $*" >> "$TD/calls"; case "$1" in list-timezones) echo Europe/London;; show) echo no;; esac'
    fake systemd-detect-virt 'exit 1'
    # The shared files come from this part's copies. With flag.nofile.NAME the download fails, and with
    # flag.cut.NAME only the first lines arrive, as many as the flag says.
    fake curl 'o=; while [ $# -gt 0 ]; do case $1 in -o) o=$2; shift 2;; http*) u=$1; shift;; *) shift;; esac; done; f='"$SRC"'/${u##*/}; [ -f "$f" ] || f=/dev/null; case $u in https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/shared/*) f=${u##*/}; if [ -f "$TD/flag.nofile.$f" ]; then echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; elif [ -f "$TD/flag.cut.$f" ]; then head -n "$(cat "$TD/flag.cut.$f")" "$TD/scripts/shared/$f" > "$o"; else cat "$TD/scripts/shared/$f" > "$o"; fi;; */ssh/add-keys.sh) echo x > "$o";; */ssh/ssh-keys.pub) cat "$TD/keys" > "$o";; https://github.com/*.keys) echo "$u" >> "$TD/calls"; cat "$TD/github" > "$o"; cat "$TD/flag.http" 2>/dev/null || printf 200;; https://api.github.com/*) echo "$u" >> "$TD/calls"; if [ -f "$TD/flag.profile" ]; then cat "$TD/flag.profile" > "$o"; printf 200; else printf 403; fi;; https://keys.example/*) echo "$u" >> "$TD/calls"; cat "$TD/web" > "$o"; printf 200;; *) cat "$f" > "$o";; esac'
    # BSD sed needs an empty suffix after -i; GNU sed takes "-i" on its own, so it needs no fake.
    [ "$bsd" = 1 ] && fake sed 'if [ "$1" = -i ]; then shift; exec '"$SED"' -i "" "$@"; else exec '"$SED"' "$@"; fi'
    for c in apt-get useradd usermod ufw fail2ban-client apt-config tailscale sysctl sudo docker cloudflared debconf-set-selections add-apt-repository; do fake $c "echo \"$c \$*\" >> \$TD/calls"; done
    fake ufw 'echo "ufw $*" >> "$TD/calls"; [ "$*" != "show added" ] || cat "$TD/flag.added" 2>/dev/null; [ "$1" != status ] || [ ! -f "$TD/flag.ufwon" ] || echo "Default: deny (incoming), allow (outgoing)"; true'
    # The Proxmox fakes replace some of the ones above, so they live in their own folder.
    BIN=$STORE/bin-pve
    # Notes go to $TD/note-first and $TD/note, not to calls: other cases look for step names there.
    fake pct 'if [ "$1 $3" = "set --description" ]; then echo "pct set $2 --description" >> "$TD/calls"; [ ! -f "$TD/flag.nonote" ] || exit 1; [ -f "$TD/note-first" ] || printf "%s\n" "$4" > "$TD/note-first"; printf "%s\n" "$4" > "$TD/note"; exit; fi; echo "pct $*" >> "$TD/calls"; echo "$1 $(umask)" >> "$TD/umasks"; for last; do :; done; [ "$1" != create ] || cp "$last" "$TD/ctkeys" 2>/dev/null; [ "$1" != create ] || [ ! -f "$TD/flag.nocreate" ] || exit 1;[ "$1" = exec ] || exit 0; shift 3; [ "$1" != env ] || shift 6; case $1 in getent) if [ "$2" = passwd ]; then echo "$3:x:1000:1000::/home/$3:/bin/bash"; else [ ! -f "$TD/flag.nonet" ]; fi;; hostname) echo 10.0.0.5;; *) for a; do case $a in https://*) [ ! -f "$TD/flag.fail.${a##*/}" ] || exit 1;; esac; done;; esac'
    fake pveam 'case $1 in available) printf "system ubuntu-24.04-standard_24.04-2_amd64.tar.zst\nsystem ubuntu-24.10-standard_24.10-1_amd64.tar.zst\n";; list) ;; *) echo "pveam $*" >> "$TD/calls";; esac'
    fake pvesm 'case "$*" in *vztmpl) printf "Name Type Status\nlocal dir active\n";; *rootdir) printf "Name Type Status\nlocal dir active\nlocal-lvm lvmthin active\n";; esac'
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
(cd "$SRC" && cp ./*.sh ubuntu/*.sh proxmox/*.sh ../ssh/*.sh "$T/scripts/" && cp shared/*.sh "$T/scripts/shared/")
inplace() { if [ "$bsd" = 1 ]; then "$SED" -i '' "$@"; else "$SED" -i "$@"; fi; }
inplace -E "s#(^|[^A-Za-z.])/(etc|run|usr/share|var/log)/#\1$T/root/\2/#g; s#mkdir -p /run#mkdir -p $T/root/run#" "$T/scripts"/*.sh "$T/scripts/shared"/*.sh
copies=(); for f in "$T/scripts"/*.sh; do [ "${f##*/}" = git.sh ] || copies+=("$f"); done
inplace 's#^set -eu$#set -eu; . "$TD/scripts/functions"#' "${copies[@]}"
BIN=$T/bin

reset() {
    ran=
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
# Same as run, but inside a real terminal, with one typed answer per question. It fails if a question comes before the start block.
typed() { s=$1; a=$2; shift 2; started "$s" "$@"; PATH="$TESTPATH" HOME="$T/root/home/me" XDG_STATE_HOME="$T/xdg" "$PYTHON" "$TESTS_LIB/ptyrun.py" "$T/scripts/$s" "$T/out" "$a" "$@"; rc=$?; }

C="$T/root/etc/ssh/sshd_config.d/00-harden-ssh.conf"
F="$T/root/etc/fail2ban/jail.d/zz-sshd.local"
K="$T/root/home/new/.ssh/authorized_keys"
B="$T/root/home/me/.bashrc"
S="$T/root/var/log/febkosq8-utils-scripts"
NAMEPAT='[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4}_[0-9]{2}-[0-9]{2}-[0-9]{2}_UTC\.log'
TIMEPAT='[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC'
# Usage: version_of FILE. A script has its version in a variable, a shared file in a comment.
version_of() { sed -n "s/^version='\(.*\)'$/\1/p; s/^# Version: //p" "$T/scripts/$1"; }
logs() { ls "$1" 2>/dev/null | grep -Ec "^$2-$NAMEPAT$"; }
nodefake() { mkdir -p "$T/root/home/me/.nvm" "$T/nodebin"; echo 'nvm() { [ "$1" != which ] || echo '"$T"'/nodebin/node; }' > "$T/root/home/me/.nvm/nvm.sh"; ln -f "$STORE/nodebin"/* "$T/nodebin"/; }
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
reset; run firewall.sh; L="$S/$(readlink "$S/firewall-latest.log")"; line="^\[$TIMEPAT\] \[[A-Z]+\] \[core\]"; b=
n=$(grep -Ec "$line [0-9]+ of [0-9]+: " "$T/out"); for i in common questions; do grep -Eq "$line [0-9]+ of $n: $i\.sh $(version_of "shared/$i.sh")$" "$T/out" || b="$b $i.sh"; done
grep -E "$line (Loading|[0-9]+ of|Loaded) " "$T/out" > "$T/a1"
expect "exit code 0, a line with the number of files, one for each file with its version and one with the time it took, all with the full UTC time, and the same lines in the state file"; ok "common: shared files are shown while they load. Missing:$b" '[ $rc = 0 ] && [ -z "$b" ] && grep -q "Loading $n shared files from GitHub\.$" "$T/a1" && grep -Eq "\[SUCCESS\] \[core\] Loaded $n files in [0-9]+s\.$" "$T/a1" && [ "$(wc -l < "$T/a1")" -eq $((n+2)) ] && grep -E "$line (Loading|[0-9]+ of|Loaded) " "$L" | cmp - "$T/a1"'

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
reset; echo 'Port 22' >> "$T/root/etc/ssh/sshd_config"; run harden-ssh.sh --ssh-port 2222 --user me; expect "exit code 1, no new settings file, and the output says port 22 is already set"; ok "other Port line refused" '[ $rc = 1 ] && [ ! -f "$C" ] && grep -q "already sets port 22" "$T/out"'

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
reset; touch "$T/flag.ts"; run firewall.sh --firewall-forward-tailscale; expect "exit code 0, traffic in from Tailscale is allowed, and it is forwarded to eth0"; ok "firewall tailscale" '[ $rc = 0 ] && grep -q "ufw allow in on tailscale0" "$T/calls" && grep -q "route allow in on tailscale0 out on eth0" "$T/calls"'

#@ firewall
reset; printf "Added user rules:\nufw allow in on eth1 to any port 2222 proto tcp comment 'SSH over eth1 on port 2222'\nufw allow in on eth0 to any port 22 proto tcp comment 'SSH over eth0 on port 22'\nufw allow 80/tcp comment 'web'\nufw route allow in on tailscale0 out on eth9 comment 'Forward Tailscale to eth9'\n" > "$T/flag.added"; run firewall.sh
expect "exit code 0, the old eth1 and eth9 rules are deleted, the eth0 and port 80 rules stay, and the new rule comes before the first delete"; ok "firewall removes its old rules only" '[ $rc = 0 ] && grep -q "^ufw delete allow in on eth1 to any port 2222 proto tcp$" "$T/calls" && grep -q "^ufw route delete allow in on tailscale0 out on eth9$" "$T/calls" && ! grep -q "delete allow in on eth0" "$T/calls" && ! grep -q "delete allow 80" "$T/calls" && [ "$(grep -n "ufw allow in on eth0" "$T/calls" | head -1 | cut -d: -f1)" -lt "$(grep -n "ufw delete" "$T/calls" | cut -d: -f1)" ]'

#@ firewall
reset; run firewall.sh --firewall-allow-ports 80,443,22,51820/udp,80; one=$rc; grep "Extra port" "$T/calls" > "$T/a1"
sed "s/ comment \(.*\)/ comment '\1'/" "$T/a1" > "$T/flag.added"; : > "$T/calls"; run firewall.sh --firewall-allow-ports 443; one=$one$rc; grep "ufw delete" "$T/calls" > "$T/a2"; b=
: > "$T/calls"; for a in 0 65536 443/tcp 80, 80,,443 "80, 443" 80,abc; do run firewall.sh --firewall-allow-ports "$a"; [ $rc = 1 ] && grep -q "ERROR.*Not a port: " "$T/out" && ! grep -q ufw "$T/calls" || b="$b $a"; done
expect "one rule each for 80, 443 and 51820/udp and none more for the SSH port, a rerun with only 443 deletes the other two, and a list with a bad port changes nothing"; ok "firewall --firewall-allow-ports. Not refused:$b" '[ $one = 00 ] && [ "$(sed "s/ comment.*//" "$T/a1" | paste -sd "|" -)" = "ufw allow in on eth0 to any port 80 proto tcp|ufw allow in on eth0 to any port 443 proto tcp|ufw allow in on eth0 to any port 51820 proto udp" ] && [ "$(paste -sd "|" "$T/a2")" = "ufw delete allow in on eth0 to any port 80 proto tcp|ufw delete allow in on eth0 to any port 51820 proto udp" ] && [ -z "$b" ]'

#@ firewall
reset; fake firewall-cmd ':'; run firewall.sh; expect "exit code 1, the failed check names firewalld, and ufw is never called"; ok "firewalld clash refused" '[ $rc = 1 ] && grep -q "\[ERROR\] \[firewall\] Check failed: firewalld is already running" "$T/out" && ! grep -q ufw "$T/calls"'

#@ firewall
reset; run firewall.sh --verbose; L="$S/$(readlink "$S/firewall-latest.log")"; sed -E "s/^\[$TIMEPAT\] //" "$T/out" > "$T/now"; sed -E "s/^\[$TIMEPAT\] //" "$L" > "$T/a1"
printf '%s\n' '[DEBUG] [firewall] Check 2 starts: is OpenSSH server installed.' '[SUCCESS] [firewall] Check passed: OpenSSH server is installed.' '[DEBUG] [firewall] Check 2 finished in Ns.' > "$T/a2"
expect "exit code 0, all 4 checks pass before the first ufw line, and check 2 has its start, result and end in this order, on the screen and in the state file"; ok "machine checks: each one is shown, with start and end" '[ $rc = 0 ] && [ "$(grep -c "Check passed: " "$T/now")" = 4 ] && grep -qxF "[SUCCESS] [firewall] All 4 checks passed." "$T/now" && for f in now a1; do grep -A2 "Check 2 starts" "$T/$f" | sed -E "s/in [0-9]+s/in Ns/" | cmp -s - "$T/a2" || exit 1; done'
run firewall.sh; L="$S/$(readlink "$S/firewall-latest.log")"; expect "no DEBUG line on the screen, the result is, and the start and end are in the state file"; ok "machine checks: start and end only with --verbose" '! grep -q "DEBUG" "$T/out" && grep -q "Check passed: running as root\." "$T/out" && grep -q "\[DEBUG\] \[firewall\] Check 1 starts: " "$L" && grep -q "\[DEBUG\] \[firewall\] Check 1 finished in " "$L"'

#@ firewall
reset; own_fakes; rm "$T/bin/sshd"; fake firewall-cmd ':'; b=; for a in '' --no-state-file; do run firewall.sh $a; [ $rc = 1 ] && [ "$(sed -nE "s/^\[$TIMEPAT\] //; /Check(ing| )|checks/p" "$T/out" | cut -c1-61 | paste -sd "|" -)" = "[INFO] [firewall] Checking this machine.|[SUCCESS] [firewall] Check passed: running as root.|[ERROR] [firewall] Check failed: OpenSSH server is not instal|[ERROR] [firewall] Check failed: firewalld is already running|[SUCCESS] [firewall] Check passed: UFW is installed.|[ERROR] [firewall] 2 of 4 checks failed. Nothing was changed." ] || b="$b ${a:-default}"; done
expect "exit code 1, all 4 checks are shown in their order with both failures, then the count, with and without a state file, and no system command is called"; ok "machine checks: two failures are both shown:$b" '[ -z "$b" ] && [ ! -s "$T/calls" ]'

#@ fail2ban
reset; run fail2ban.sh --fail2ban-never-ban 192.168.1.0/24 --fail2ban-never-ban fd00::/8; expect "exit code 0, the port is 22, and both given ranges are on the ignore line after the Tailscale range"; ok "fail2ban" '[ $rc = 0 ] && grep -q "^port = 22$" "$F" && grep -q "100.64.0.0/10 192.168.1.0/24 fd00::/8$" "$F"'
b=; for a in abc 01.2.3.4 999.999.999.999/999 10.0.0.0/33 fd00::/129 1::2::3; do run fail2ban.sh --fail2ban-never-ban "$a"; [ $rc = 1 ] && grep -qF "Not an address or range: $a." "$T/out" || b="$b $a"; done; expect "exit code 1 and a message that names the address, for each of 6 bad addresses"; ok "fail2ban bad address. Not refused:$b" '[ -z "$b" ]'

#@ fail2ban
reset; run fail2ban.sh --fail2ban-ban-after-failed-logins 5 --fail2ban-ban-duration 7d; one=$rc; grep -E "^(bantime|findtime|maxretry) " "$F" > "$T/a1"; b=
for a in "after-failed-logins 0" "after-failed-logins 2.5" "after-failed-logins x" "duration 1" "duration 0h" "duration 1w"; do run fail2ban.sh --fail2ban-ban-$a; [ $rc = 1 ] && grep -Eq "ERROR.*Not a (number of failed logins|ban time): ${a#* }\. " "$T/out" || b="$b $a,"; done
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
    expect "exit code 0 when $p has no htop, one WARN line that names htop, the other five tools are installed, and the time zone is still set"; ok "base tools on $p, one missing" '[ $rc = 0 ] && [ "$(grep -c "\[WARN\].*Could not install" "$T/out")" = 1 ] && grep -q "\[WARN\].*Could not install htop\." "$T/out" && [ "$(grep -Eo " (unzip|jq|rsync|tmux|$d)$" "$T/calls" | tr -d "\n")" = " unzip jq rsync tmux $d" ] && grep -q "set-timezone Europe/London" "$T/calls"'
done

#@ base-system
for p in dnf pacman; do reset; own_fakes; rm "$T/bin/apt-get"; fake $p "echo \"$p \$*\" >> $T/calls"; run base-system.sh; expect "exit code 0, and $p is called on a system without apt-get"; ok "base on $p" '[ $rc = 0 ] && grep -q "^$p " "$T/calls"'; done

#@ login-messages
reset; echo old > "$T/root/etc/ssh/sshrc"; run login-messages.sh; expect "exit code 0, the old sshrc has a backup, and SSH shows the login banner"; ok "login messages" '[ $rc = 0 ] && ls "$T"/root/etc/ssh/sshrc.*.bak >/dev/null && grep -q "^Banner .*login-banner.txt$" "$T"/root/etc/ssh/sshd_config.d/*'
run login-messages.sh; expect "exit code 0, and still 1 backup of sshrc"; ok "again: no second backup" '[ $rc = 0 ] && [ "$(ls "$T"/root/etc/ssh/sshrc.*.bak | wc -l)" -eq 1 ]'

#@ quiet-messages
reset; printf 'session optional pam_motd.so motd=x\n# pam_motd.so\n' > "$T/root/etc/pam.d/sshd"; run quiet-messages.sh; run quiet-messages.sh; expect "exit code 0, and the welcome text line has one # in front after two runs"; ok "quiet, twice" '[ $rc = 0 ] && [ "$(head -1 "$T/root/etc/pam.d/sshd")" = "#session optional pam_motd.so motd=x" ]'

#@ auto-updates
reset; run auto-updates.sh --auto-updates-reboot-at 03:30; expect "exit code 0, automatic restart is on, the system name is left for apt to fill in, and the updates run at 03:00"; ok "updates" '[ $rc = 0 ] && grep -q "Automatic-Reboot \"true\"" "$T/root/etc/apt/apt.conf.d/52auto-updates" && grep -q "{distro_id}:" "$T/root/etc/apt/apt.conf.d/52auto-updates" && grep -q "03:00" "$T/root/etc/systemd/system/apt-daily-upgrade.timer.d/override.conf"'

#@ auto-updates
reset; run auto-updates.sh; expect "automatic restart is off in the update settings"; ok "no reboot by default" 'grep -q "Automatic-Reboot \"false\"" "$T/root/etc/apt/apt.conf.d/52auto-updates"'

#@ latest-git
reset; run latest-git.sh; expect "exit code 0, and a package source is added"; ok "latest git" '[ $rc = 0 ] && grep -q "^add-apt-repository " "$T/calls"'
reset; echo ID=debian > "$T/root/etc/os-release"; run latest-git.sh; expect "exit code 1, and no system command is called"; ok "latest git refuses Debian" '[ $rc = 1 ] && [ ! -s "$T/calls" ]'

#@ shell-profile
reset; printf 'mine1\n\n# <--Febkosq8 .bashrc - start-->\nold\n# <--Febkosq8 .bashrc - end-->\nmine2\n' > "$B"; run shell-profile.sh; cp "$B" "$T/b1"; run shell-profile.sh
expect "exit code 0, a second run changes nothing, your own lines stay, the old block text is gone, and there is 1 start line and 1 end line"; ok "shell profile" '[ $rc = 0 ] && cmp -s "$B" "$T/b1" && grep -q mine1 "$B" && grep -q mine2 "$B" && ! grep -q "^old$" "$B" && [ "$(grep -c "^# <--Febkosq8 .bashrc - start-->$" "$B")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 .bashrc - end-->$" "$B")" = 1 ]'

#@ shell-profile
reset; printf '# <--Febkosq8 .bashrc - start-->\nkeep me\n' > "$B"; run shell-profile.sh; expect "exit code 1, and the line after a start line with no end line stays"; ok "broken block refused" '[ $rc = 1 ] && grep -q "keep me" "$B"'

#@ git
reset; run git.sh --git-name 'A B' --git-email a@b.c --git-use-github-ssh; run git.sh --git-name 'A B' --git-email a@b.c --git-use-github-ssh
expect "exit code 0, and exactly 2 GitHub address rules in the Git settings after two runs"; ok "git both addresses, no repeats" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global --get-all url.git@github.com:.insteadOf | wc -l)" -eq 2 ]'

#@ tailscale
reset; run tailscale.sh --tailscale-routes 10.0.0.0/24,fd00::/64 --tailscale-exit-node; expect "exit code 0, both routes are given to Tailscale, and the forwarding settings file is not empty"; ok "tailscale" '[ $rc = 0 ] && grep -q "advertise-routes=10.0.0.0/24,fd00::/64" "$T/calls" && [ -s "$T/root/etc/sysctl.d/99-tailscale.conf" ]'

#@ docker
reset; run docker.sh --user me; expect "exit code 0, and the user me joins the docker group"; ok "docker" '[ $rc = 0 ] && grep -q "usermod -aG docker me" "$T/calls"'

#@ cloudflared
reset; mkdir -p "$T/root/usr/share/keyrings" "$T/root/etc/apt/sources.list.d"; run cloudflared.sh; expect "exit code 0"; ok "cloudflared" '[ $rc = 0 ]'

#@ vscode
reset; mkdir -p "$T/root/usr/share/keyrings" "$T/root/etc/apt/sources.list.d"; run vscode.sh; expect "exit code 0, and the package source names its signing key"; ok "vscode" '[ $rc = 0 ] && grep -q "Signed-By" "$T/root/etc/apt/sources.list.d/vscode.sources"'

#@ remote-desktop
reset; fake xfce4-session :; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0; expect "exit code 1, the failed check names UFW, and nothing is installed while the firewall is off"; ok "rdp needs firewall" '[ $rc = 1 ] && grep -q "Check failed: UFW must be on" "$T/out" && ! grep -q apt-get "$T/calls"'
fake ufw 'echo "ufw $*" >> '"$T"'/calls; [ "$1" != status ] || echo "Default: deny (incoming), allow (outgoing)"'; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0; expect "exit code 0, port 3389 is opened on eth0, and the session file starts Xfce"; ok "rdp" '[ $rc = 0 ] && grep -q "allow in on eth0 to any port 3389" "$T/calls" && grep -q "exec xfce4-session" "$T/root/home/me/.xsession"'

#@ remote-desktop
reset; fake xfce4-session :; touch "$T/flag.ufwon"; printf "ufw allow in on eth9 to any port 3389 proto tcp comment 'Remote Desktop over eth9'\nufw allow in on eth0 to any port 3389 proto tcp comment 'Remote Desktop over eth0'\n" > "$T/flag.added"; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0; expect "exit code 0, the old eth9 rule is deleted, and the eth0 rule stays"; ok "rdp removes old interface rule" '[ $rc = 0 ] && grep -q "^ufw delete allow in on eth9 to any port 3389 proto tcp$" "$T/calls" && ! grep -q "delete allow in on eth0" "$T/calls"'

#@ node
reset; nodefake; N="$T/root/home/me"; printf 'mine\n' > "$N/.bashrc"; : > "$N/.zshrc"; run node.sh --node-version 24 --pnpm; cp "$N/.bashrc" "$T/b1"; run node.sh --node-version 24 --pnpm
expect "exit code 0, a second run changes nothing, 1 Node block in the Bash and Zsh files, your own line stays, pnpm is installed, and libatomic is not"; ok "node block, twice" '[ $rc = 0 ] && cmp -s "$N/.bashrc" "$T/b1" && [ "$(grep -c "^# <--Febkosq8 node - start-->$" "$N/.bashrc")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 node - end-->$" "$N/.bashrc")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 node - start-->$" "$N/.zshrc")" = 1 ] && grep -q "^mine$" "$N/.bashrc" && grep -q "npm install -g pnpm" "$T/calls" && ! grep -q "libatomic" "$T/calls"'

#@ ubuntu-container
# A note that cannot be written must not change anything else.
reset; pve; touch "$T/flag.nonote"; umask 077; run ubuntu-container.sh --defaults $P; umask 022
expect "exit code 0, a warning about the note of container 100, and the output says the container is ready at 10.0.0.5"; ok "note: failed write only warns" '[ $rc = 0 ] && grep -q "\[WARN\].*Could not write the note of container 100" "$T/out" && grep -q "is ready at 10.0.0.5" "$T/out"'
expect "exit code 0, umask 0022 for every create and exec, container 100 is made from the newest long-term Ubuntu with the default options and a host name of ubuntu- and 8 random letters or digits, the template is downloaded, and the container starts"; ok "container defaults" '[ $rc = 0 ] && grep -Eq "pct create 100 .*--hostname ubuntu-[a-z0-9]{8} " "$T/calls" && [ "$(grep -E "^(create|exec) " "$T/umasks" | sort -u | tr "\n" " ")" = "create 0022 exec 0022 " ] && grep -q "pct create 100 local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst .*--rootfs local-lvm:8 .*ip=dhcp .*--unprivileged 1 --features nesting=1 --onboot 1 --ssh-public-keys" "$T/calls" && grep -q "pveam download local ubuntu-24.04" "$T/calls" && grep -q "pct start 100" "$T/calls"'
expect "the 9 default steps run once each, from base-system to auto-updates, in the fixed order"; ok "container steps in order" '[ "$(grep -Eo "setup/[a-z0-9/-]+\.sh" "$T/calls" | tr "\n" " ")" = "setup/base-system.sh setup/create-user.sh setup/harden-ssh.sh setup/firewall.sh setup/fail2ban.sh setup/shell-profile.sh setup/login-messages.sh setup/ubuntu/quiet-messages.sh setup/ubuntu/auto-updates.sh " ]'
expect "base-system gets the time zone, create-user the user and the keys of root, harden-ssh the port and user, and user steps run as me in the home folder of me"; ok "container step options" 'grep -q "base-system.sh --defaults --timezone Europe/London" "$T/calls" && grep -q "create-user.sh --defaults --user me --add-user-public-ssh-keys root$" "$T/calls" && grep -q "harden-ssh.sh --defaults --ssh-port 22 --user me" "$T/calls" && grep -q "runuser -u me -- env HOME=/home/me" "$T/calls"'
expect "sudo without a password is on only during the shell-profile step, and the output shows the SSH command"; ok "container temp sudo only around the user step" '[ "$(awk "/NOPASSWD/ { print \"on\" } /rm -f .*99-ubuntu-container-setup/ { print \"off\" } /setup\/(fail2ban|shell-profile|login-messages)\.sh/ { print \"step\" }" "$T/calls" | tr "\n" " ")" = "step on step off step " ] && grep -q "ssh -p 22 me@10.0.0.5" "$T/out"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --docker --tailscale --pnpm --zsh --git-name 'A B' --git-email a@b.c --add-febkosq8-public-ssh-keys --passwordless-sudo --skip firewall --skip fail2ban --cloudflared --latest-git
expect "exit code 0, the container gets the Docker and Tailscale settings, every chosen extra runs with its options, the note has the key option, and the skipped steps and the temporary sudo rule are absent"; ok "container extras" '[ $rc = 0 ] && grep -q "nesting=1,keyctl=1" "$T/calls" && grep -q "pct set 100 --dev0 /dev/net/tun" "$T/calls" && grep -q "node.sh --defaults --pnpm$" "$T/calls" && grep -q "shell-profile.sh --defaults --default-zsh" "$T/calls" && grep -q "git.sh --defaults --git-name A B --git-email a@b.c" "$T/calls" && grep -q "create-user.sh .* --add-febkosq8-public-ssh-keys --passwordless-sudo$" "$T/calls" && grep -q -e "--add-febkosq8-public-ssh-keys" "$T/note" && ! grep -Eq "firewall.sh|fail2ban.sh|99-ubuntu" "$T/calls" && grep -q tailscale.sh "$T/calls" && grep -q latest-git.sh "$T/calls" && grep -q cloudflared.sh "$T/calls"'

#@ ubuntu-container
for a in "--defaults --user me" "--defaults --user me --add-file-public-ssh-keys $T/hostkey.pub --id 101" "--user me --add-file-public-ssh-keys $T/hostkey.pub --cores badinput"; do reset; pve; run ubuntu-container.sh $a; expect "exit code 1, and no container is made"; ok "container refuses: $a" '[ $rc = 1 ] && ! grep -q "pct create" "$T/calls"'; done

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.shell-profile.sh"; run ubuntu-container.sh --defaults $P; expect "exit code 1, and the temporary sudo rule is removed after shell-profile fails"; ok "container temp sudo removed on failure" '[ $rc = 1 ] && grep -q "rm -f .*99-ubuntu-container-setup" "$T/calls"'

#@ ubuntu-container
reset; pve; fake sleep :; touch "$T/flag.nonet"; run ubuntu-container.sh --defaults $P; expect "exit code 1, a message about no working network, and no setup step runs"; ok "container no network" '[ $rc = 1 ] && grep -q "no working network" "$T/out" && ! grep -q base-system "$T/calls"'

#@ firewall
reset; run firewall.sh; L="$S/$(ls "$S" | grep -E "^firewall-$NAMEPAT$")"; expect "exit code 0 and 1 state file, with title, version, repository, options, user, start, end, exit code 0 and run time"; ok "state: one file per run, header and exit code" '[ $rc = 0 ] && [ "$(logs "$S" firewall)" = 1 ] && [ "$(sed -n 1p "$L")" = "Firewall setup" ] && [ "$(sed -n 2p "$L")" = "firewall.sh $(version_of firewall.sh)" ] && [ "$(sed -n 3p "$L")" = "https://github.com/febkosq8/utils-scripts" ] && grep -q "^Args: $" "$L" && grep -q "^User: me$" "$L" && grep -Eq "^Start: $TIMEPAT$" "$L" && grep -q "^Exit code: 0$" "$L" && grep -Eq "^End: $TIMEPAT$" "$L" && grep -q "^Run time: " "$L"'
expect "the state folder has mode 0700 and the file 0600"; ok "state: folder 0700, file 0600" '[ "$(mode "$S")" = 0700 ] && [ "$(mode "$L")" = 0600 ]'
expect "every line on the screen is also in the state file"; ok "state: holds every line shown on screen" '(while IFS= read -r l; do grep -Fqx -- "$l" "$L" || exit 1; done < "$T/out")'
expect "no DEBUG line on the screen, and at least one in the state file"; ok "DEBUG only in the state file without --verbose" '! grep -q "\[DEBUG\]" "$T/out" && grep -q "\[DEBUG\] \[firewall\]" "$L"'

#@ common questions keys
# One awk reads the shared files, then all scripts. It prints the number of scripts with the loader block, then
# each script with another loader block and each function of a shared file that is written again somewhere.
reset; read -r n b <<< "$(cd "$SRC" && awk '
    function file_end() { if (c != "") { n++; if (first == "") first = c; else if (c != first) bad = bad " " file }; c = "" }
    FNR == 1 { file_end(); file = FILENAME }
    /^# <--Febkosq8 loader - start-->$/ { x = 1 }
    x { c = c $0 "\n" }
    /^# <--Febkosq8 loader - end-->$/ { x = 0 }
    /^[a-z_0-9]+\(\)/ { name = $0; sub(/\(.*/, "", name); if (name in shared) bad = bad " " file ":" name; if (file ~ /^shared/) shared[name] = 1 }
    END { file_end(); print n + 0 bad }' shared/*.sh ./*.sh ubuntu/*.sh proxmox/*.sh)"
expect "18 scripts have the loader block, all the same, and no function of a shared file is written a second time"; ok "common: one loader block in all 18 scripts, and no copies of shared functions: $b" '[ -z "$b" ] && [ "$n" = 18 ]'

#@ base-system
reset; fake apt-get 'echo "apt-get said $*"'; run base-system.sh --timezone Europe/London; L="$S/$(readlink "$S/base-system-latest.log")"; expect "exit code 0, the apt-get update text is on the screen and in the state file, and the install text is in the state file"; ok "state: command output copied" '[ $rc = 0 ] && grep -q "^apt-get said .* update$" "$T/out" && grep -q "^apt-get said .* update$" "$L" && grep -q "^apt-get said .* install -y " "$L"'

#@ firewall
reset; run firewall.sh --firewall-interface nope; L="$S/$(readlink "$S/firewall-latest.log")"; expect "exit code 1, 1 state file with exit code 1 and the error about interface nope, and the failure line is in the file and last on the screen"; ok "state: failed run records the code" '[ $rc = 1 ] && [ "$(logs "$S" firewall)" = 1 ] && grep -q "^Exit code: 1$" "$L" && grep -Eq "\[ERROR\] \[firewall\] .*nope" "$L" && grep -Eq "\[ERROR\] \[core\] Failed after [0-9]+s, exit code 1\.$" "$L" && tail -1 "$T/out" | grep -Eq "\[ERROR\] \[core\] Failed after [0-9]+s, exit code 1\.$"'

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
reset; run firewall.sh --state-dir "$T/mystate"; expect "exit code 0, 1 state file and the latest link in the given folder with mode 0700, the output shows that path, and nothing is in the default folder"; ok "--state-dir puts the file there" '[ $rc = 0 ] && grep -Eq "^State file : $T/mystate/firewall-$NAMEPAT$" "$T/out" && [ -f "$(sed -n "s/^State file : //p" "$T/out")" ] && [ "$(logs "$T/mystate" firewall)" = 1 ] && [ -L "$T/mystate/firewall-latest.log" ] && [ ! -e "$S" ] && [ "$(mode "$T/mystate")" = 0700 ] && grep -q "State file: $T/mystate/firewall-" "$T/out"'

#@ firewall
reset; run firewall.sh --no-state-file; expect "exit code 0, the head says none, the next line says the run is not saved, the last line has the run time, and there is no state file or folder"; ok "--no-state-file leaves nothing" '[ $rc = 0 ] && grep -A1 -x "State file : none" "$T/out" | tail -1 | grep -Eq "^\[$TIMEPAT\] \[INFO\] \[core\] This run is not saved to a local state file\.$" && tail -1 "$T/out" | grep -Eq "\[SUCCESS\] \[core\] Finished in [0-9]+s\.$" && [ ! -e "$S" ] && [ ! -e "$T/xdg" ]'
rm -rf "$T/d"; run firewall.sh --no-state-file --state-dir "$T/d"; one=$rc$(grep -c "\[ERROR\]" "$T/out"); : > "$T/calls"; run firewall.sh --state-dir "$T/d" --no-state-file
expect "exit code 1 and one error in both orders, no folder is made, and no system command is called"; ok "--no-state-file with --state-dir is refused" '[ $one$rc = 111 ] && grep -q "\[ERROR\] \[core\] --no-state-file and --state-dir cannot be used together" "$T/out" && [ ! -e "$T/d" ] && [ ! -e "$S" ] && [ ! -s "$T/calls" ]'
run firewall.sh --firewall-allow-ports --no-state-file; expect "exit code 1, and there is a state file, as the text is the value of another option here"; ok "--no-state-file as a value is not the switch" '[ $rc = 1 ] && [ "$(logs "$S" firewall)" = 1 ]'

#@ auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode
reset; b=
for n in auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode; do
  run $n.sh --no-state-file --wrong; [ $rc = 1 ] && grep -q "Unknown option: --wrong" "$T/out" && tail -1 "$T/out" | grep -Eq "\[ERROR\] \[core\] Failed after [0-9]+s, exit code 1\.$" || b="$b $n"; done
expect "all 18 scripts take the switch, refuse only the wrong option next to it, end with the failure line, and leave no state file or folder"; ok "--no-state-file on every script, in a failed run:$b" '[ -z "$b" ] && [ ! -e "$S" ] && [ ! -e "$T/xdg" ]'

#@ git
reset; typed git.sh '|A B|a@b.c|y' --no-state-file; expect "exit code 0, the typed Git name is set, and there is no state file or folder"; ok "--no-state-file with questions" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global user.name)" = "A B" ] && [ ! -e "$S" ] && [ ! -e "$T/xdg" ]'

#@ create-user
reset; rm -f "$T/k2" "$T/k2.pub"; ssh-keygen -q -t ed25519 -N '' -C mine -f "$T/k2"; run create-user.sh --user me --add-private-ssh-key $(cat "$T/k2") --no-state-file
expect "exit code 1, no line of the key is on the screen, and there is no state file"; ok "--no-state-file after a pasted private key" '[ $rc = 1 ] && grep -qx "State file : none" "$T/out" && ! grep -qFf "$T/k2" "$T/out" && [ ! -e "$S" ]'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P $O --no-state-file; note_rows
expect "exit code 0, all 9 root steps and 3 user steps get the switch, the command in the note has it, the note names no log files, and nothing is left on the host"; ok "container: --no-state-file goes to every step" '[ $rc = 0 ] && [ "$(grep -c "setup/.*\.sh .*--no-state-file$" "$T/calls")" = 12 ] && [ "$(grep -c "setup/.*\.sh" "$T/calls")" = 12 ] && note_args | grep -qx "<--no-state-file>" && grep -qx "On the host: <samp>none</samp>" "$T/rows" && grep -qx "In the container: <samp>none</samp>" "$T/rows" && [ ! -e "$S" ] && [ ! -e "$T/xdg" ]'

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
k=link; reset; own_fakes; rm "$T/bin/sleep"; rm -rf "$T/d" "$T/missing"; mkdir "$T/d"; echo keep > "$T/victim"; block mk_$k; before=$(ls "$T/d"); run $G --state-dir "$T/d"; new=$(readlink "$T/d/git-latest.log")
expect "exit code 0, the file behind the link is unchanged, and the state file is a real file with a name that was free"; ok "E name taken by $k: untouched, next second used" '[ $rc = 0 ] && [ "$(cat "$T/victim")" = keep ] && [ ! -e "$T/missing" ] && [ -f "$T/d/$new" ] && [ ! -L "$T/d/$new" ] && ! echo "$before" | grep -Fqx "$new"'

#@ ubuntu-container
reset; pve; printf '%s\n' "$PUBKEY" > "$T/github"; run ubuntu-container.sh --defaults --user me --github-user https://github.com/some-name/ --add-github-user-public-ssh-keys $O --state-dir "$T/c s"
expect "exit code 0, the container gets the GitHub key, GitHub is read once, create-user copies the keys of root, harden-ssh runs, and the note has the account name"; ok "container GitHub keys: passed on, read once, in the note" '[ $rc = 0 ] && [ "$(cut -d" " -f1,2 "$T/ctkeys")" = "$(echo "$PUBKEY" | cut -d" " -f1,2)" ] && [ "$(grep -c "^https://github.com/some-name.keys$" "$T/calls")" = 1 ] && grep -q "create-user.sh --defaults --user me --add-user-public-ssh-keys root --state-dir $T/c s$" "$T/calls" && grep -q harden-ssh.sh "$T/calls" && note_args | paste -sd " " - | grep -q "<--github-user> <some-name> <--add-github-user-public-ssh-keys>"'
expect "exit code 0, all 9 root steps get the state folder, and the 3 user steps run without it"; ok "D root steps get --state-dir, user steps do not" '[ $rc = 0 ] && [ "$(grep -c "setup/.*--state-dir $T/c s" "$T/calls")" = 9 ] && [ "$(grep -Ec "setup/(shell-profile|git|node)\.sh" "$T/calls")" = 3 ] && ! grep -E "setup/(shell-profile|git|node)\.sh" "$T/calls" | grep -q state-dir'

#@ base-system
reset; own_fakes; rm -f "$T/bin"/*; : > "$T/out"
for c in apt apt-get dnf pacman ufw systemctl sudo sshd useradd usermod passwd docker curl install; do ! PATH="$TESTPATH" type -P "$c" >> "$T/out"; done
expect "none of 14 system commands, such as apt-get and sudo, is found once the fakes are gone"; ok "no real system command can be reached" '[ ! -s "$T/out" ]'

#@ firewall
reset; run firewall.sh; expect "exit code 0, port 22 is opened on eth0, and there is no rule for Tailscale"; ok "firewall default" '[ $rc = 0 ] && grep -q "ufw allow in on eth0 to any port 22 " "$T/calls" && ! grep -q tailscale0 "$T/calls"'
expect "the first allow rule comes before the firewall is turned on"; ok "ssh allowed before enable" '[ "$(grep -n "ufw allow in" "$T/calls" | head -1 | cut -d: -f1)" -lt "$(grep -n "force enable" "$T/calls" | cut -d: -f1)" ]'
expect "exit code 0, incoming is blocked and outgoing allowed before the firewall turns on, and no other default is set"; ok "firewall blocks incoming, before it turns on" '[ $rc = 0 ] && [ "$(at "ufw default deny incoming")" -lt "$(at "ufw --force enable")" ] && [ "$(at "ufw default allow outgoing")" -lt "$(at "ufw --force enable")" ] && [ "$(grep -c "^ufw default " "$T/calls")" = 2 ]'
expect "the SSH rule for eth0 is for TCP port 22, and the firewall service is enabled"; ok "firewall opens SSH for TCP only, starts at boot" 'grep -qx "ufw allow in on eth0 to any port 22 proto tcp comment SSH over eth0 on port 22" "$T/calls" && grep -qx "systemctl enable --quiet ufw.service" "$T/calls"'

#@ harden-ssh
reset; run harden-ssh.sh --ssh-port 2222 --user me
b=; for l in 'PermitRootLogin no' 'PermitEmptyPasswords no' 'PubkeyAuthentication yes' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'X11Forwarding no' 'MaxAuthTries 3' 'AllowUsers me'; do grep -qx "$l" "$C" || b="$b, $l"; done
expect "all 8 login limits are in the settings file, such as no root login and no passwords"; ok "harden sets every option. Missing: ${b#, }" '[ -z "$b" ]'
expect "the real sshd finds no error in the settings"; ok "sshd accepts the file harden writes" '"$STORE/bin/sshd" -t'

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
reset; pve; run ubuntu-container.sh --defaults $P --dns 1.1.1.1 --firewall-allow-ports 80,51820/udp --fail2ban-never-ban 10.0.0.0/8 --fail2ban-never-ban fd00::1 --auto-updates-reboot-at 03:30 --docker --docker-without-sudo --pnpm --node-version 'lts/*' --git-name A --git-email a@b.c --git-use-github-ssh; note_rows; note_args > "$T/a1"; b=
for a in 'pct create .* --nameserver 1.1.1.1' 'firewall.sh --defaults --firewall-allow-ports 80,51820/udp$' 'fail2ban.sh --defaults --fail2ban-never-ban 10.0.0.0/8 --fail2ban-never-ban fd00::1$' 'auto-updates.sh --defaults --auto-updates-reboot-at 03:30$' 'docker.sh --defaults --user me$' 'node.sh --defaults --node-version lts/[*] --pnpm$' 'git.sh --defaults --git-name A --git-email a@b.c --git-use-github-ssh$'; do grep -q -e "$a" "$T/calls" || b="$b $a,"; done
for a in 'DNS server:1.1.1.1' 'Open ports:80, 51820/udp' 'Never banned:10.0.0.0/8, fd00::1' 'Restart time:03:30' 'Docker no sudo:me' 'Node.js version:lts/*' 'GitHub over SSH:yes'; do grep -qxF "${a%%:*}: ${a#*:}" "$T/rows" && grep -qxF "$(printf '  %-16s %s' "${a%%:*}" "${a#*:}")" "$T/out" || b="$b $a,"; done
for a in --dns --firewall-allow-ports --fail2ban-never-ban --auto-updates-reboot-at --docker-without-sudo --node-version --git-use-github-ssh; do grep -qxF -e "<$a>" "$T/a1" || b="$b $a,"; done
expect "exit code 0, each step and pct create gets its value, and the summary, the note and its command show all seven"; ok "container options for the steps: passed on and shown. Missing:$b" '[ $rc = 0 ] && [ -z "$b" ]'
: > "$T/calls"; b=; for a in --docker-without-sudo "--node-version 24" --git-use-github-ssh "--firewall-allow-ports 80 --skip firewall" "--fail2ban-never-ban 1.2.3.4 --skip fail2ban" "--auto-updates-reboot-at 03:30 --skip auto-updates" "--dns abc" "--firewall-allow-ports 80,0" "--fail2ban-never-ban abc" "--auto-updates-reboot-at 25:00" "--node --node-version abc"; do run ubuntu-container.sh --defaults $P $a; [ $rc = 1 ] && grep -Eq -e "ERROR.*(${a%% *} needs|Not an? )" "$T/out" && ! grep -q "pct create" "$T/calls" || b="$b $a,"; done
expect "exit code 1, an error and no container, for each of 6 options without their step and 5 bad values"; ok "container options for the steps: refused when they cannot work:$b" '[ -z "$b" ]'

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
rm "$T/flag.profile"; run git.sh --defaults --github-user octocat; expect "Git gets the public name and the noreply address, a given name wins, and exit code 1 with the old settings kept when GitHub cannot be read"; ok "git: name and email from the GitHub user" '[ "$one, $rc" = "0 The Octocat 583231+octocat@users.noreply.github.com, 0 Al, 1" ] && [ "$(gitconf user.name)" = Al ] && grep -q "ERROR.*Git name and email from github.com/octocat" "$T/out"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --ssh-allow-root-login --ssh-allow-password-login --passwordless-sudo; note_rows; note_args > "$T/a1"; one=$rc
expect "exit code 0, harden-ssh gets both flags, the note and its command show them, and the output says that me and root still need a password"; ok "container login flags: passed on and shown" '[ $rc = 0 ] && grep -q "harden-ssh.sh --defaults --ssh-port 22 --user me --ssh-allow-root-login --ssh-allow-password-login$" "$T/calls" && grep -qx "Root login: with a key or a password" "$T/rows" && grep -qx "Password login: yes" "$T/rows" && grep -qx -e "<--ssh-allow-root-login>" "$T/a1" && grep -qx -e "<--ssh-allow-password-login>" "$T/a1" && grep -q "me has no password, so password logins will not work" "$T/out" && grep -q "pct exec 100 -- passwd root" "$T/out"'
: > "$T/calls"; b=; for a in "$P --ssh-allow-password-login --skip harden-ssh" "--user me --add-febkosq8-public-ssh-keys --ssh-allow-root-login"; do run ubuntu-container.sh --defaults $a; [ $rc = 1 ] && grep -Eq "ERROR.*(need the harden-ssh step|root needs an SSH key)" "$T/out" && ! grep -q "pct create" "$T/calls" || b="$b $a,"; done
expect "exit code 1 and no container, for a flag without the harden-ssh step and for root login when root gets no key"; ok "container login flags: refused when they cannot work:$b" '[ -z "$b" ]'

#@ fail2ban
reset; run fail2ban.sh; b=
for l in 'enabled = true' 'port = 22' 'backend = systemd' 'ignoreip = 127.0.0.1/8 ::1 100.64.0.0/10' 'bantime = 1h' 'findtime = 10m' 'maxretry = 3' 'banaction = nftables-multiport'; do grep -qxF "$l" "$F" || b="$b, $l"; done
expect "all 8 settings are in the file, such as 3 tries in 10 minutes and a ban of 1 hour"; ok "fail2ban sets every option. Missing: ${b#, }" '[ -z "$b" ]'
expect "the fail2ban service is enabled and restarted"; ok "fail2ban starts now and at boot" 'grep -qx "systemctl enable --quiet fail2ban" "$T/calls" && grep -qx "systemctl restart fail2ban" "$T/calls"'

#@ remote-desktop
reset; fake xfce4-session :; touch "$T/flag.ufwon"; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0
expect "exit code 0, and the only allow rule is TCP port 3389 on eth0"; ok "rdp opens TCP on one interface only" '[ $rc = 0 ] && [ "$(grep "^ufw .*allow" "$T/calls")" = "ufw allow in on eth0 to any port 3389 proto tcp comment Remote Desktop over eth0" ]'
fake ufw 'echo "ufw $*" >> "$TD/calls"; [ "$1" != status ] || echo "Default: allow (incoming), allow (outgoing)"'; : > "$T/calls"; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0
expect "exit code 1, no port is opened, and nothing is installed"; ok "rdp refuses a firewall that allows incoming" '[ $rc = 1 ] && ! grep -Eq "ufw allow|apt-get" "$T/calls"'

#@ create-user
reset; mkdir -p "$T/root/home/new/.ssh"; echo "ssh-ed25519 AAAAold old" > "$K"; chmod 666 "$K"; fake install 'echo "install $*" >> "$TD/calls"; exec "$STORE/bin/install" "$@"'; run create-user.sh --user new --add-user-public-ssh-keys ubuntu
expect "exit code 0, 3 keys in the file, and the old key is one of them"; ok "create user keeps the keys that were there" '[ $rc = 0 ] && [ "$(wc -l < "$K")" -eq 3 ] && grep -qx "ssh-ed25519 AAAAold old" "$K"'
expect "mode 0700 for the .ssh folder, 0600 for the key file and 0440 for the sudo rule"; ok "create user: file modes" '[ "$(mode "$T/root/home/new/.ssh")" = 0700 ] && [ "$(mode "$K")" = 0600 ] && [ "$(mode "$T/root/etc/sudoers.d/90-new")" = 0440 ]'
expect "the new user owns the .ssh folder and the key file, and root owns the sudo rule"; ok "create user: file owners" 'grep -q "^install -d -m 700 -o new -g grp .*/new/.ssh$" "$T/calls" && grep -q "^install -m 600 -o new -g grp .*/authorized_keys$" "$T/calls" && grep -q "^install -m 440 -o root -g root .*/90-new$" "$T/calls"'

#@ create-user
reset; fake visudo 'exit 1'; run create-user.sh --user new; expect "exit code 1, and no sudo rule file after visudo rejects it"; ok "create user: bad sudo rule not installed" '[ $rc = 1 ] && [ ! -e "$T/root/etc/sudoers.d/90-new" ]'
reset; run create-user.sh --user root; expect "exit code 1, and no system command is called"; ok "create user refuses root" '[ $rc = 1 ] && [ ! -s "$T/calls" ]'

#@ harden-ssh
reset; typed harden-ssh.sh $'99999|2222||| \e[B ';expect "an error for port 99999, then exit code 0 with port 2222 and the users me and ubuntu in the settings"; ok "ask: harden, bad port asked again" 'grep -q "ERROR.*Not a valid port: 99999" "$T/out" && [ $rc = 0 ] && grep -q "^AllowUsers me ubuntu$" "$C" && grep -q "^Port 2222" "$C"'

#@ create-user
reset; mkdir -p "$T/root/home/new"; printf '%s\n' "$PUBKEY" > "$T/web"; typed create-user.sh $'\e[B\e[B |http://keys.example/k|https://keys.example/k|||||' --user new; expect "exit code 0, an error for the http address, a question before the key is added, and with only Enter no key and no sudo without a password"; ok "ask: create user, no is the default" '[ $rc = 0 ] && ! grep -q NOPASSWD "$T/root/etc/sudoers.d/90-new" && grep -q "ERROR.*must start with https" "$T/out" && grep -q "Add this key" "$T/out" && [ ! -e "$K" ]'

#@ firewall
reset; touch "$T/flag.ts"; typed firewall.sh ' |dawda|y'; expect "an error for a bad yes or no answer, then exit code 0, no rule for the unticked eth0, and a forward rule"; ok "ask: firewall, unticked with keys" 'grep -q "ERROR.*y for yes" "$T/out" && [ $rc = 0 ] && ! grep -q "allow in on eth0 to" "$T/calls" && grep -q "route allow" "$T/calls"'

#@ firewall
reset; typed firewall.sh $'\x03'; expect "exit code 1, the terminal settings are as before, the cursor is visible again, and ufw is never called"; ok "ask: Ctrl-C in a checkbox list puts the terminal back" '[ $rc = 1 ] && grep -q "^TTY SAME" "$T/out" && grep -qF "[?25h" "$T/out" && ! grep -q ufw "$T/calls"'
reset; TERM=dumb typed firewall.sh '9|1 2|'; expect "exit code 0, an error for number 9, no rule for eth0, and a rule for eth1"; ok "ask: firewall, numbers on a simple terminal" '[ $rc = 0 ] && grep -q "ERROR.*numbers from 1 to 2" "$T/out" && ! grep -q "allow in on eth0" "$T/calls" && grep -q "allow in on eth1" "$T/calls"'

#@ tailscale
# A slow copy to the state file must not let a question overtake what was printed before it.
reset; slowtee 0.3; typed tailscale.sh '10.0.0.0/33|10.0.0.0/24,fd00::/129|10.0.0.0/24|y|y'; expect "exit code 0, an error for each of the 2 bad ranges, and Tailscale accepts routes"; ok "ask: tailscale, slow copy" '[ $rc = 0 ] && [ "$(grep -Ec "ERROR.*range: (10.0.0.0/33|fd00::/129)\." "$T/out")" = 2 ] && grep -q "accept-routes=true" "$T/calls"'

#@ shell-profile
reset; typed shell-profile.sh 'y|y'; expect "exit code 0, the Zsh settings file is not empty, and the default shell is changed"; ok "ask: shell" '[ $rc = 0 ] && [ -s "$T/root/home/me/.zshrc" ] && grep -q "usermod -s" "$T/calls"'

#@ git
reset; typed git.sh '|A B|dwa|a@b.c|y'; expect "exit code 0, and the Git name is A B, as typed"; ok "ask: git" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global user.name)" = "A B" ]'

#@ ubuntu-container
reset; pve; typed ubuntu-container.sh "101||web|9|1|1||badinput|4|||2||192.168.1.9/24||192.168.1.1|dawda|||me|"$'\e[B ||'" |$T/hostkey.pub||||2222|||"$'\e[B \e[B\e[B '"|y|Alex||a@b.c|"
expect "exit code 0, and one error for each of the 7 bad answers"; ok "ask: container, bad answers asked again" '[ $rc = 0 ] && [ "$(grep -Ec "\[ERROR\].*(101 is already|from 1 to 2, not: 9|cores: badinput|needs a gateway|not: dawda|needs an SSH key|needs an email)" "$T/out")" = 7 ]'
expect "the container is made with the typed answers, only the ticked steps run, in order and with their options, and a password is set for me"; ok "ask: container, numbers and ticks used" 'grep -q "pct create 100 local:vztmpl/ubuntu-24.04.*--hostname web .*--cores 4 .*--rootfs local:8 --net0 name=eth0,bridge=vmbr1,ip=192.168.1.9/24,gw=192.168.1.1 --unprivileged 1" "$T/calls" && [ "$(grep -Eo "setup/[a-z0-9/-]+\.sh" "$T/calls" | sed "s#.*/##" | tr "\n" " ")" = "base-system.sh create-user.sh git.sh harden-ssh.sh fail2ban.sh shell-profile.sh docker.sh node.sh login-messages.sh quiet-messages.sh auto-updates.sh " ] && grep -q "node.sh --defaults --pnpm$" "$T/calls" && grep -q "harden-ssh.sh --defaults --ssh-port 2222" "$T/calls" && grep -q "git.sh --defaults --git-name Alex" "$T/calls" && grep -q "passwd me" "$T/calls"'
# The questions take a while, so a time taken after them would not match the state file's name.
note_args > "$T/a1"; time=$(sed -n 's/^<div>Made \(.*\) by .*/\1/p' "$T/note"); made=$(echo "$time" | tr ' :' '_-')
expect "the command in the note has exactly the options that match the answers, the time in the note is a full UTC time, and a state file with that time exists"; ok "note: every answer is in the command, and the time is the state file's" '[ "$(paste -sd " " "$T/a1")" = "<--defaults> <--user> <me> <--hostname> <web> <--ubuntu> <24.04> <--template-storage> <local> <--storage> <local> <--disk> <8> <--cores> <4> <--memory> <2048> <--swap> <512> <--bridge> <vmbr1> <--ip> <192.168.1.9/24> <--gateway> <192.168.1.1> <--start-on-boot> <--add-file-public-ssh-keys> <$T/hostkey.pub> <--timezone> <Europe/London> <--ssh-port> <2222> <--skip> <firewall> <--docker> <--docker-without-sudo> <--node> <--pnpm> <--git-name> <Alex> <--git-email> <a@b.c>" ] && echo "$time" | grep -Eqx "$TIMEPAT" && [ -f "$S/ubuntu-container-$made.log" ]'

#@ create-user
reset; mkdir -p "$T/root/home/new/.ssh"; ssh-keygen -q -t ed25519 -N '' -C x -f "$T/k2" <<< y >/dev/null; printf '%s\n\n# mine\n' "$PUBKEY" > "$K"
{ cat "$T/k2.pub"; echo "$PUBKEY"; echo "command=\"x\" $PUBKEY"; echo 'ssh-ed25519 AAAAbad x'; } > "$T/github"
printf '%s\n\n# mine\n# <--Febkosq8 GitHub keys - start-->\n%s github.com/some-name\n# <--Febkosq8 GitHub keys - end-->\n' "$PUBKEY" "$(cut -d" " -f1,2 "$T/k2.pub")" > "$T/want"
run create-user.sh --user new --github-user @some-name --add-github-user-public-ssh-keys; cp "$K" "$T/k3"; run create-user.sh --user new --github-user github.com/some-name.keys --add-github-user-public-ssh-keys
expect "exit code 0, your own lines and 1 new key in a GitHub block, the same file after a rerun, mode 0600, 2 lines left out, and the key's fingerprint is shown"; ok "GitHub keys: block, own lines kept, bad lines dropped, rerun the same" '[ $rc = 0 ] && cmp "$K" "$T/k3" && cmp "$K" "$T/want" && [ "$(mode "$K")" = 0600 ] && grep -q "Left out 2 lines" "$T/out" && grep -q "$(ssh-keygen -lf "$T/k2.pub" | cut -d" " -f2)" "$T/out"'
echo '<html>junk</html>' > "$T/github"; run create-user.sh --user new --github-user some-name --add-github-user-public-ssh-keys; expect "exit code 1, a message that these are not keys, and the key file is unchanged"; ok "GitHub keys: an answer that is not keys is refused" '[ $rc = 1 ] && grep -q "not keys" "$T/out" && cmp "$K" "$T/k3"'
printf 404 > "$T/flag.http"; run create-user.sh --user new --github-user some-name --add-github-user-public-ssh-keys; expect "exit code 1, a message that there is no such account, and the key file is unchanged"; ok "GitHub keys: no such account keeps the old keys" '[ $rc = 1 ] && grep -q "no account called some-name" "$T/out" && cmp "$K" "$T/k3"'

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
run create-user.sh --user me --add-user-public-ssh-keys ubuntu; same "copied key lifts a limit"; grep -q "WARN.*Left out 1 " "$T/out" || b="$b not said,"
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
expect "exit code 0, and container 120 is made with the given address, gateway and VLAN, privileged, and not started on boot"; ok "container fixed address" '[ $rc = 0 ] && grep -q "pct create 120 .*ip=192.168.1.50/24,gw=192.168.1.1,tag=20 .*--unprivileged 0 --features nesting=1 --onboot 0" "$T/calls"'
expect "exit code 0, the container gets 2 keys with no repeats, the address is read once, create-user copies the keys of root, and the note has the address in the command and in the details"; ok "container address keys: passed on, once each, quoted in the note" '[ $rc = 0 ] && [ "$(wc -l < "$T/ctkeys")" -eq 2 ] && [ "$(grep -cxF "$U" "$T/calls")" = 1 ] && grep -q "create-user.sh --defaults --user me --add-user-public-ssh-keys root$" "$T/calls" && grep -A1 -xF -e "<--add-url-public-ssh-keys>" "$T/a1" | grep -qxF "<$U>" && grep -qF "github.com/some-name (1), https://keys.example/k?a=1&amp;b=" "$T/rows"'

#@ ubuntu-container
reset; pve; mkdir "$T/k s"; cp "$T/hostkey.pub" "$T/k s/it's.pub"
run ubuntu-container.sh --defaults --user me --add-file-public-ssh-keys "$T/k s/it's.pub" --git-name "O'Neil \`B\` \$X 5%41" --git-email a@b.c --docker --pm2 --skip fail2ban --ssh-port 2222 --passwordless-sudo --state-dir "$T/c <&s"
note_rows
expect "exit code 0, the first note says setup is running, the last says finished, with version, SSH command, steps, extras, sudo and log files, no key in it, and no temporary sudo rule"; ok "note: script, result and details" '[ $rc = 0 ] && grep -q "Setup is running</h4>" "$T/note-first" && grep -q "<td>not ready yet</td>" "$T/note-first" && grep -q "good\"></i> Setup finished</h4>" "$T/note" && grep -q "<a href=\"https://github.com/febkosq8/utils-scripts\">ubuntu-container.sh</a> $(version_of ubuntu-container.sh)</div>$" "$T/note" && ! grep -q AAAA "$T/note" && grep -qx "SSH: <code>ssh -p 2222 me@10.0.0.5</code> (from DHCP, can change)" "$T/rows" && grep -qx "Steps skipped: fail2ban" "$T/rows" && grep -qx "Extras: git, docker, node, pm2" "$T/rows" && grep -qx "Steps done: base-system, create-user, git, harden-ssh, firewall, shell-profile, docker, node, login-messages, quiet-messages, auto-updates" "$T/rows" && ! grep -q NOPASSWD "$T/calls" && grep -qx "Privileged: no" "$T/rows" && grep -qx "Sudo: no password needed" "$T/rows" && grep -q "pct enter 100" "$T/rows" && grep -q "^On the host: <samp>$T/c &lt;&amp;s/ubuntu-container-" "$T/rows" && grep -q "^In the container: .*<br><samp>/home/me/.local/state/" "$T/rows"'
note_args > "$T/a1"
expect "the command in the note has exactly the options of this run, odd characters included, without the ID and host name"; ok "note: command has every option, no ID, no random host name" '[ "$(paste -sd " " "$T/a1")" = "<--defaults> <--user> <me> <--ubuntu> <24.04> <--template-storage> <local> <--storage> <local-lvm> <--disk> <8> <--cores> <2> <--memory> <2048> <--swap> <512> <--bridge> <vmbr0> <--ip> <dhcp> <--start-on-boot> <--add-file-public-ssh-keys> <$T/k s/it'"'"'s.pub> <--passwordless-sudo> <--timezone> <Europe/London> <--ssh-port> <2222> <--skip> <fail2ban> <--docker> <--node> <--pm2> <--git-name> <O'"'"'Neil \`B\` \$X 5%41> <--git-email> <a@b.c> <--state-dir> <$T/c <&s>" ]'

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.firewall.sh"; run ubuntu-container.sh --defaults $P; note_rows
expect "exit code 1, the output shows how to remove the container, fail2ban does not run, and the note says it stopped at firewall and lists the 3 steps done"; ok "container failed step stops, named in the note" '[ $rc = 1 ] && grep -q "pct destroy 100" "$T/out" && ! grep -q fail2ban.sh "$T/calls" && grep -q "critical\"></i> Setup stopped at firewall</h4>" "$T/note" && grep -q "^SSH: .*(may not work yet)$" "$T/rows" && grep -qx "Steps done: base-system, create-user, harden-ssh" "$T/rows" && grep -qx "Steps skipped: none" "$T/rows"'

#@ ubuntu-container
reset; pve; touch "$T/flag.nocreate"; run ubuntu-container.sh --defaults $P; expect "exit code 1, making the container is tried, and no note is written"; ok "note: none when Proxmox made no container" '[ $rc = 1 ] && grep -q "pct create" "$T/calls" && ! grep -q "description" "$T/calls"'

#@ ubuntu-container
reset; pve; echo "$PUBKEY" > "$T/github"; printf '{\n  "login": "octocat",\n  "id": 583231,\n  "bio": "\\"name\\": \\"Fake\\", ",\n  "name": "The Octocat",\n  "email": null\n}\n' > "$T/flag.profile"
run ubuntu-container.sh --defaults --user me --github-user octocat --add-github-user-public-ssh-keys; note_rows; note_args > "$T/a1"
expect "exit code 0, Git is set up as The Octocat with the noreply address of that account, and the summary, the note and the command in the note show both"; ok "Git from GitHub: name, and noreply for a hidden email" 'M=583231+octocat@users.noreply.github.com; [ $rc = 0 ] && grep -q "git.sh --defaults --git-name The Octocat --git-email $M$" "$T/calls" && grep -q "^  Git  *The Octocat <$M>$" "$T/out" && grep -qx "Git: The Octocat &lt;$M&gt;" "$T/rows" && paste -sd " " "$T/a1" | grep -q "<--git-name> <The Octocat> <--git-email> <$M>"'

#@ ubuntu-container
reset; pve; echo "$PUBKEY" > "$T/github"; printf '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$T/flag.profile"; b=
R="--user me --github-user octocat --add-github-user-public-ssh-keys --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --passwordless-sudo --timezone Europe/London --skip shell-profile --skip harden-ssh --tailscale --docker --docker-without-sudo --node --pnpm --pm2 --cloudflared --latest-git"
typed ubuntu-container.sh '|||n|Al|al@b.c|n' $R; grep -q "Set up Git as The Octocat <o@b.c>, from GitHub?" "$T/out" && grep -q "^  Git  *Al <al@b.c>" "$T/out" || b="$b typed,"
run ubuntu-container.sh --defaults $R --git-name Al; grep -q "git.sh --defaults --git-name Al --git-email o@b.c$" "$T/calls" || b="$b only the name given,"
: > "$T/calls"; run ubuntu-container.sh --defaults $R --git-name Al --git-email al@b.c; grep -q "git.sh --defaults --git-name Al --git-email al@b.c$" "$T/calls" && ! grep -q api.github.com "$T/calls" || b="$b both given,"
expect "a no to the GitHub values leads to the typed ones, a given name is used with the GitHub email, and with both given GitHub is not asked"; ok "Git from GitHub: a typed or given name and email win:$b" '[ -z "$b" ]'

#@ ubuntu-container
reset; pve; echo "$PUBKEY" > "$T/github"; run ubuntu-container.sh --defaults --user me --github-user octocat --add-github-user-public-ssh-keys; one=$rc; grep -c "WARN.*Git name and email.*403" "$T/out" > "$T/a1"
printf '{"login":"octocat","name":"The Octocat"}' > "$T/flag.profile"; run ubuntu-container.sh --defaults --user me --github-user octocat --add-github-user-public-ssh-keys; grep -c "WARN.*Git name and email" "$T/out" >> "$T/a1"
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
typed create-user.sh "|y|"$'\e[B \e[B | \e[B \e[B\e[B '"|$T/p/bad|$T/p/ec|" --user me; tr -d '\r' < "$T/out" > "$T/a1"
expect "exit code 0, root's login key is left out, each other key is shown with its own public key, two of one type and a file that is no key are asked again, and the three chosen keys are copied with mode 0600"; ok "private key list: shown by public key, chosen, copied" '[ $rc = 0 ] && grep -q "Left out $R/own\. It can log in" "$T/a1" && ! grep -q "^key.* $R/own" "$T/a1" && grep -A1 "^key2 *$D/one$" "$T/a1" | grep -qF " $one" && grep -A1 "^key1 *$R/work$" "$T/a1" | grep -Eq "^ +ssh-rsa AAAA.{16}\.\.\..{16} wo\[31mrk$" && grep -q "ERROR.*$D/one and $D/two have the same type" "$T/a1" && grep -q "ERROR.*$T/p/bad is not a private SSH key" "$T/a1" && cmp "$D/one" "$D/id_ed25519" && cmp "$R/work" "$D/id_rsa" && cmp "$T/p/ec" "$D/id_ecdsa" && [ "$(mode "$D/id_ed25519") $(mode "$D/id_rsa") $(mode "$D/id_ecdsa")" = "0600 0600 0600" ] && ! grep -hv -e ----- "$R/own" "$R/work" "$D/one" "$D/two" "$T/p/ec" | grep -rqFf - "$T/out" "$S"'

#@ create-user ubuntu-container
reset; pve; R="$T/root/home/root/.ssh"; mkdir -p "$R" "$T/p"; rm -f "$T"/p/*; for i in own two; do ssh-keygen -q -t ed25519 -N '' -C $i -f "$T/p/$i"; done; ssh-keygen -q -t ecdsa -N '' -C ec -f "$T/p/ec"; cp "$T/p/own.pub" "$R/authorized_keys"
run create-user.sh --user me --add-private-ssh-key "$T/p/own"; one=$rc$(grep -c "WARN.*$T/p/own can log in to this machine as root" "$T/out")
run ubuntu-container.sh --defaults $P --add-private-ssh-key "$T/p/own" --add-private-ssh-key "$T/p/ec"; one=$one$rc$(grep -c "WARN.*$T/p/own can log in to this machine as root" "$T/out"); note_args | paste -sd " " - > "$T/a1"
expect "exit code 0 and one warning from both scripts, and the container gets both keys, with both paths in the note and the copies removed"; ok "private key: root's own login key is allowed with a warning, the option can repeat" '[ $one = 0101 ] && grep -q "create-user.sh .*--add-private-ssh-key [^ ]*/id_ecdsa --add-private-ssh-key [^ ]*/id_ed25519" "$T/calls" && grep -q "rm -rf .*setup-key" "$T/calls" && grep -qF -e "<--add-private-ssh-key> <$T/p/own> <--add-private-ssh-key> <$T/p/ec>" "$T/a1"'

#@ create-user ubuntu-container
reset; pve; mkdir -p "$T/p"; rm -f "$T"/p/*; for i in one two; do ssh-keygen -q -t ed25519 -N '' -C $i -f "$T/p/$i"; done; : > "$T/calls"; one=
for s in "create-user.sh --user me" "ubuntu-container.sh --defaults $P"; do run $s --add-private-ssh-key "$T/p/one" --add-private-ssh-key "$T/p/two"; one=$one$rc$(grep -c "ERROR.*$T/p/one and $T/p/two have the same type" "$T/out"); done
expect "exit code 1 and one error that names both files, from both scripts, before anything is made"; ok "private key: two of one type are refused" '[ $one = 1111 ] && ! grep -Eq "pct create|usermod|useradd|adduser" "$T/calls"'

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

#@ ubuntu-container
# The slow copy checks that the summary is on the screen before the question about it, so it
# stops for a while at the last line of the summary.
reset; pve; fake tee 'while IFS= read -r l; do case $l in "  Extras "*) '"$SLEEP"' 1;; esac; printf "%s\n" "$l"; done | "$STORE/tools/tee" "$@"'; typed ubuntu-container.sh "|||n" $P --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --add-febkosq8-public-ssh-keys --passwordless-sudo --timezone Europe/London --skip shell-profile --ssh-port 22 --ssh-allow-root-login --ssh-allow-password-login --tailscale --docker --docker-without-sudo --node --pnpm --pm2 --cloudflared --latest-git --git-name a --git-email a@b.c; expect "exit code 1 after the answer no, the whole summary is shown before the question, nothing is created, and there is no other question"; ok "ask: container, only the confirm" '[ $rc = 1 ] && sed "/Create the container/q" "$T/out" | grep -q "^  Extras " && grep -q "Nothing was created" "$T/out" && ! grep -q "pct create" "$T/calls" && [ "$(grep -c "): $" "$T/out")" -le 1 ]'
