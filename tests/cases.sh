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
stamp_at() { if [ "$bsd" = 1 ]; then LC_ALL=C date -r "$1" +%d-%b-%Y_%H-%M-%S; else LC_ALL=C date -d "@$1" +%d-%b-%Y_%H-%M-%S; fi; }

# A fake command writes $TD, the temp folder of the part that runs it, so one copy of the file
# works for every part. That matters on macOS: the first run of a NEW program file costs about
# a tenth of a second there, so the fakes are written once per test run into $STORE and every
# part hard-links them in. Links share the file, so fake() unlinks before it writes.
BIN=$STORE/bin
fake() { rm -f "$BIN/$1"; printf '#!/bin/bash\n%s\n' "$2" > "$BIN/$1"; chmod +x "$BIN/$1"; }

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
    BIN=$STORE/bin
    fake id 'case "$*" in -u) echo 0;; -un) echo me;; "-gn "*) echo grp;; *) [ "$1" != nobody2 ];; esac'
    fake getent 'if [ "$*" = passwd ]; then for u in root me ubuntu; do echo "$u:x:1000:1000::$TD/root/home/$u:/bin/sh"; done; elif [ "$1" = passwd ]; then echo "$2:x:1:1::$TD/root/home/$2:/bin/sh"; else echo "$2:x:9:"; fi'
    fake sshd "$SSHD"' "$@" -f "$TD/root/etc/ssh/sshd_config"'
    fake install 'a=(); while [ $# -gt 0 ]; do case $1 in -o|-g) shift 2;; -D) shift;; *) a+=("$1"); shift;; esac; done; '"$INSTALL"' "${a[@]}"'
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
    fake curl 'o=; while [ $# -gt 0 ]; do case $1 in -o) o=$2; shift 2;; http*) u=$1; shift;; *) shift;; esac; done; f='"$SRC"'/${u##*/}; [ -f "$f" ] || f=/dev/null; case $u in */ssh/add-keys.sh) echo x > "$o";; */ssh/ssh-keys.pub) cat "$TD/keys" > "$o";; https://github.com/*.keys) echo "$u" >> "$TD/calls"; cat "$TD/github" > "$o"; cat "$TD/flag.http" 2>/dev/null || printf 200;; *) cat "$f" > "$o";; esac'
    # BSD sed needs an empty suffix after -i; GNU sed takes "-i" on its own, so it needs no fake.
    [ "$bsd" = 1 ] && fake sed 'if [ "$1" = -i ]; then shift; '"$SED"' -i "" "$@"; else '"$SED"' "$@"; fi'
    for c in apt-get useradd usermod ufw fail2ban-client apt-config tailscale sysctl sudo docker cloudflared debconf-set-selections add-apt-repository; do fake $c "echo \"$c \$*\" >> \$TD/calls"; done
    fake ufw 'echo "ufw $*" >> "$TD/calls"; [ "$*" != "show added" ] || cat "$TD/flag.added" 2>/dev/null; [ "$1" != status ] || [ ! -f "$TD/flag.ufwon" ] || echo "Default: deny (incoming), allow (outgoing)"; true'
    # The Proxmox fakes replace some of the ones above, so they live in their own folder.
    BIN=$STORE/bin-pve
    # Notes go to $TD/note-first and $TD/note, not to calls: other cases look for step names there.
    fake pct 'if [ "$1 $3" = "set --description" ]; then echo "pct set $2 --description" >> "$TD/calls"; [ ! -f "$TD/flag.nonote" ] || exit 1; [ -f "$TD/note-first" ] || printf "%s\n" "$4" > "$TD/note-first"; printf "%s\n" "$4" > "$TD/note"; exit; fi; echo "pct $*" >> "$TD/calls"; echo "$1 $(umask)" >> "$TD/umasks"; [ "$1" != create ] || cp "${@: -1}" "$TD/ctkeys" 2>/dev/null; [ "$1" != create ] || [ ! -f "$TD/flag.nocreate" ] || exit 1;[ "$1" = exec ] || exit 0; shift 3; [ "$1" != env ] || shift 6; case $1 in getent) if [ "$2" = passwd ]; then echo "$3:x:1000:1000::/home/$3:/bin/bash"; else [ ! -f "$TD/flag.nonet" ]; fi;; hostname) echo 10.0.0.5;; *) for a; do case $a in https://*) [ ! -f "$TD/flag.fail.${a##*/}" ] || exit 1;; esac; done;; esac'
    fake pveam 'case $1 in available) printf "system ubuntu-24.04-standard_24.04-2_amd64.tar.zst\nsystem ubuntu-24.10-standard_24.10-1_amd64.tar.zst\n";; list) ;; *) echo "pveam $*" >> "$TD/calls";; esac'
    fake pvesm 'case "$*" in *vztmpl) printf "Name Type Status\nlocal dir active\n";; *rootdir) printf "Name Type Status\nlocal dir active\nlocal-lvm lvmthin active\n";; esac'
    fake pvesh 'case "$*" in *"--vmid 101"*) exit 1;; *--vmid*) :;; *) echo 100;; esac'
    fake timedatectl 'case "$1" in list-timezones) echo Europe/London;; show) echo Europe/London;; esac'
    printf '#!/bin/sh\necho v24.0.0\n' > "$STORE/nodebin/node"
    printf '#!/bin/sh\necho "npm $*" >> "$TD/calls"\n' > "$STORE/nodebin/npm"
    chmod +x "$STORE/nodebin"/*
}
[ -z "${STORE_INIT-}" ] || { store_build; exit 0; }

T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
export TD=$T
pass=0; bad=0
ok() { if eval "$2"; then pass=$((pass+1)); else bad=$((bad+1)); echo "FAIL: $1"; sed 's/^/    /' "$T/out"; fi; }
cp "$STORE/hostkey" "$STORE/hostkey.pub" "$T/"
PUBKEY=$(cat "$T/hostkey.pub")

# The script copies hold this part's own temp path, so they are made once per part, not per case.
mkdir -p "$T/scripts"
for f in $(cd "$SRC" && ls ./*.sh ubuntu/*.sh proxmox/*.sh ../ssh/*.sh); do
    sed -E "s#(^|[^A-Za-z.])/(etc|run|usr/share|var/log)/#\1$T/root/\2/#g; s#mkdir -p /run#mkdir -p $T/root/run#" "$SRC/$f" > "$T/scripts/$(basename "$f")"
done
BIN=$T/bin

reset() {
    rm -rf "${T:?}/root" "$T/bin" "$T/xdg"
    mkdir "$T/bin"; ln "$STORE/bin"/* "$T/bin"/
    mkdir -p "$T"/root/etc/{ssh/sshd_config.d,apt/apt.conf.d,systemd/system,sudoers.d,fail2ban/jail.d,sysctl.d,pam.d} "$T/root/run" "$T"/root/home/{me,ubuntu}/.ssh
    : > "$T/calls"; rm -f "$T"/flag.* "$T"/note* "$T/umasks"
    printf 'Include %s/root/etc/ssh/sshd_config.d/*.conf\nHostKey %s\nUsePAM yes\nX11Forwarding yes\n' "$T" "$T/hostkey" > "$T/root/etc/ssh/sshd_config"
    printf 'PasswordAuthentication yes\n' > "$T/root/etc/ssh/sshd_config.d/50-cloud-init.conf"
    echo 'ID=ubuntu' > "$T/root/etc/os-release"
    printf '%s\n' "$PUBKEY" > "$T/root/home/me/.ssh/authorized_keys"
    printf '%s\nssh-rsa AAAAother x\n' "$PUBKEY" > "$T/root/home/ubuntu/.ssh/authorized_keys"
}

# Only the fakes and TOOLS, so a command with no fake is "not found" and never the real one.
TESTPATH=$T/bin:$STORE/tools
PYTHON=$(command -v python3)
# Usage: at LINE. The line number of the first call that is exactly LINE.
at() { grep -nxF -- "$1" "$T/calls" | head -1 | cut -d: -f1; }
run() { s=$1; shift; env -u SUDO_USER PATH="$TESTPATH" HOME="$T/root/home/me" XDG_STATE_HOME="$T/xdg" dash "$T/scripts/$s" "$@" >"$T/out" 2>&1 </dev/null; rc=$?; }
# Usage: slowtee SECONDS. Makes the copy to the state file start late, as on a busy computer.
slowtee() { fake tee "$SLEEP $1;exec $STORE/tools/tee \"\$@\""; }
# Same as run, but inside a real terminal, with one typed answer per question. It fails if a question comes before the start block.
typed() { s=$1; a=$2; shift 2; env -u SUDO_USER PATH="$TESTPATH" HOME="$T/root/home/me" XDG_STATE_HOME="$T/xdg" "$PYTHON" "$TESTS_LIB/ptyrun.py" "$T/scripts/$s" "$T/out" "$a" "$@"; rc=$?; }

C="$T/root/etc/ssh/sshd_config.d/00-harden-ssh.conf"
F="$T/root/etc/fail2ban/jail.d/zz-sshd.local"
K="$T/root/home/new/.ssh/authorized_keys"
B="$T/root/home/me/.bashrc"
S="$T/root/var/log/febkosq8-utils-scripts"
NAMEPAT='[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.log'
logs() { ls "$1" 2>/dev/null | grep -Ec "^$2-$NAMEPAT$"; }
nodefake() { mkdir -p "$T/root/home/me/.nvm" "$T/nodebin"; echo 'nvm() { [ "$1" != which ] || echo '"$T"'/nodebin/node; }' > "$T/root/home/me/.nvm/nvm.sh"; ln -f "$STORE/nodebin"/* "$T/nodebin"/; }
# Puts the Proxmox fakes in place, over the ones reset() linked in.
pve() { ln -f "$STORE/bin-pve"/* "$T/bin"/; P="--user me --ssh-key-file $T/hostkey.pub"; }
# Runs the command in the container's note with a fake curl and sh, and prints each option on its own line.
note_args() { sed -n '/^```sh$/,/^```$/p' "$T/note" | sed '1d;$d' > "$T/note.sh"; (curl() { :; }; sh() { shift 2; printf '<%s>\n' "$@"; }; . "$T/note.sh"); }
# Puts the note's table rows in $T/rows, as "Name: value".
note_rows() { sed -n 's/<wbr>//g; s#^<tr><td[^>]*>\(.*\)</td><td>\(.*\)</td></tr>$#\1: \2#p' "$T/note" > "$T/rows"; }
G="git.sh --name A --email a@b.c"
O="--docker --node --git-name A --git-email a@b.c"
# Puts something at the state-file names of the next 6 seconds, so a run has to look for a free one.
block() { now=$(date +%s); for i in 0 1 2 3 4 5; do eval "$1 \"\$T/d/git-$(stamp_at $((now+i))).log\""; done; }
mk_link() { ln -s "$T/victim" "$1"; }

# ---- cases ----

#@ harden-ssh
reset; run harden-ssh.sh --port 2222 --user me
ok "harden works" '[ $rc = 0 ] && grep -q "^Port 2222" "$C" && grep -q "restart ssh.service" "$T/calls"'
run harden-ssh.sh --port 2222 --user me --user ubuntu; ok "harden again, two users" '[ $rc = 0 ] && grep -q "^AllowUsers me ubuntu$" "$C"'
cp "$C" "$T/before"; touch "$T/flag.dead"; run harden-ssh.sh --port 3333 --user me
ok "dead port brings old settings back" '[ $rc = 1 ] && cmp -s "$C" "$T/before" && grep -q "old settings are back" "$T/out"'

#@ harden-ssh
reset; touch "$T/flag.socket"; run harden-ssh.sh --port 2222 --user me; ok "socket systems" '[ $rc = 0 ] && grep -q "stop ssh.service" "$T/calls" && grep -q "restart ssh.socket" "$T/calls"'

#@ harden-ssh
reset; echo 'BadOption yes' > "$T/root/etc/ssh/sshd_config.d/60-x.conf"; run harden-ssh.sh --port 2222 --user me; ok "invalid config undone" '[ $rc = 1 ] && [ ! -f "$C" ] && ! grep -q restart "$T/calls"'

#@ harden-ssh
reset; echo 'Port 22' >> "$T/root/etc/ssh/sshd_config"; run harden-ssh.sh --port 2222 --user me; ok "other Port line refused" '[ $rc = 1 ] && [ ! -f "$C" ] && grep -q "already sets port 22" "$T/out"'

#@ harden-ssh
reset; : > "$T/root/home/me/.ssh/authorized_keys"; run harden-ssh.sh --port 2222 --user me; ok "no key refused" '[ $rc = 1 ] && [ ! -f "$C" ]'

#@ harden-ssh
reset; fake ufw 'printf "Status: active\n22/tcp on eth0 ALLOW IN Anywhere\n"'; run harden-ssh.sh --port 2222 --user me; ok "blocked by ufw refused" '[ $rc = 1 ] && [ ! -f "$C" ]'

#@ harden-ssh
for a in '--port 22 --user root'; do reset; run harden-ssh.sh $a; ok "harden refuses: $a" '[ $rc = 1 ] && [ ! -f "$C" ] && [ ! -s "$T/calls" ]'; done

#@ harden-ssh
reset; fake getenforce 'echo Enforcing'; fake semanage 'echo "semanage $*" >> '"$T"'/calls; [ "$2" != -l ] || echo "ssh_port_t   tcp   22"'
run harden-ssh.sh --port 2222 --user me; ok "SELinux port added" '[ $rc = 0 ] && grep -q "semanage port -a -t ssh_port_t -p tcp 2222" "$T/calls"'

#@ firewall
reset; run firewall.sh; ok "firewall default" '[ $rc = 0 ] && grep -q "ufw allow in on eth0 to any port 22 " "$T/calls" && ! grep -q tailscale0 "$T/calls"'
ok "ssh allowed before enable" '[ "$(grep -n "ufw allow in" "$T/calls" | head -1 | cut -d: -f1)" -lt "$(grep -n "force enable" "$T/calls" | cut -d: -f1)" ]'

#@ firewall
reset; touch "$T/flag.ts"; run firewall.sh --forward-tailscale; ok "firewall tailscale" '[ $rc = 0 ] && grep -q "ufw allow in on tailscale0" "$T/calls" && grep -q "route allow in on tailscale0 out on eth0" "$T/calls"'

#@ firewall
reset; printf "Added user rules:\nufw allow in on eth1 to any port 2222 proto tcp comment 'SSH over eth1 on port 2222'\nufw allow in on eth0 to any port 22 proto tcp comment 'SSH over eth0 on port 22'\nufw allow 80/tcp comment 'web'\nufw route allow in on tailscale0 out on eth9 comment 'Forward Tailscale to eth9'\n" > "$T/flag.added"; run firewall.sh
ok "firewall removes its old rules only" '[ $rc = 0 ] && grep -q "^ufw delete allow in on eth1 to any port 2222 proto tcp$" "$T/calls" && grep -q "^ufw route delete allow in on tailscale0 out on eth9$" "$T/calls" && ! grep -q "delete allow in on eth0" "$T/calls" && ! grep -q "delete allow 80" "$T/calls" && [ "$(grep -n "ufw allow in on eth0" "$T/calls" | head -1 | cut -d: -f1)" -lt "$(grep -n "ufw delete" "$T/calls" | cut -d: -f1)" ]'

#@ firewall
reset; fake firewall-cmd ':'; run firewall.sh; ok "firewalld clash refused" '[ $rc = 1 ] && ! grep -q ufw "$T/calls"'

#@ fail2ban
reset; run fail2ban.sh --ignore 192.168.1.0/24 --ignore fd00::/8; ok "fail2ban" '[ $rc = 0 ] && grep -q "^port = 22$" "$F" && grep -q "100.64.0.0/10 192.168.1.0/24 fd00::/8$" "$F"'
b=; for a in abc 01.2.3.4 999.999.999.999/999 10.0.0.0/33 fd00::/129 1::2::3; do run fail2ban.sh --ignore "$a"; [ $rc = 1 ] && grep -qF "Not an address or range: $a." "$T/out" || b="$b $a"; done; ok "fail2ban bad address. Not refused:$b" '[ -z "$b" ]'

#@ fail2ban
reset; fake fail2ban-client '[ "$1" != -t ]'; run fail2ban.sh; ok "fail2ban bad config undone" '[ $rc = 1 ] && [ ! -f "$F" ]'

#@ create-user
reset; mkdir -p "$T/root/home/new"; run create-user.sh --user new --copy-keys-from ubuntu --add-keys --passwordless-sudo
ok "create user" '[ $rc = 0 ] && [ "$(wc -l < "$K")" -eq 2 ] && grep -q "NOPASSWD: ALL" "$T/root/etc/sudoers.d/90-new" && grep -q "runuser -u new" "$T/calls"'
run create-user.sh --user new --copy-keys-from ubuntu; ok "again: no double keys, sudo asks" '[ $rc = 0 ] && [ "$(wc -l < "$K")" -eq 2 ] && ! grep -q NOPASSWD "$T/root/etc/sudoers.d/90-new"'

#@ base-system
reset; run base-system.sh --timezone Europe/London; ok "base" '[ $rc = 0 ] && grep -q "full-upgrade" "$T/calls" && grep -q "set-ntp true" "$T/calls" && grep -q "set-timezone Europe/London" "$T/calls"'

#@ base-system
for p in dnf pacman; do reset; rm "$T/bin/apt-get"; fake $p "echo \"$p \$*\" >> $T/calls"; run base-system.sh; ok "base on $p" '[ $rc = 0 ] && grep -q "^$p " "$T/calls"'; done

#@ login-messages
reset; echo old > "$T/root/etc/ssh/sshrc"; run login-messages.sh; ok "login messages" '[ $rc = 0 ] && ls "$T"/root/etc/ssh/sshrc.*.bak >/dev/null && grep -q "^Banner .*login-banner.txt$" "$T"/root/etc/ssh/sshd_config.d/*'
run login-messages.sh; ok "again: no second backup" '[ $rc = 0 ] && [ "$(ls "$T"/root/etc/ssh/sshrc.*.bak | wc -l)" -eq 1 ]'

#@ quiet-messages
reset; printf 'session optional pam_motd.so motd=x\n# pam_motd.so\n' > "$T/root/etc/pam.d/sshd"; run quiet-messages.sh; run quiet-messages.sh; ok "quiet, twice" '[ $rc = 0 ] && [ "$(head -1 "$T/root/etc/pam.d/sshd")" = "#session optional pam_motd.so motd=x" ]'

#@ auto-updates
reset; run auto-updates.sh --reboot-at 03:30; ok "updates" '[ $rc = 0 ] && grep -q "Automatic-Reboot \"true\"" "$T/root/etc/apt/apt.conf.d/52auto-updates" && grep -q "{distro_id}:" "$T/root/etc/apt/apt.conf.d/52auto-updates" && grep -q "03:00" "$T/root/etc/systemd/system/apt-daily-upgrade.timer.d/override.conf"'

#@ auto-updates
reset; run auto-updates.sh; ok "no reboot by default" 'grep -q "Automatic-Reboot \"false\"" "$T/root/etc/apt/apt.conf.d/52auto-updates"'

#@ latest-git
reset; run latest-git.sh; ok "latest git" '[ $rc = 0 ] && grep -q "^add-apt-repository " "$T/calls"'
reset; echo ID=debian > "$T/root/etc/os-release"; run latest-git.sh; ok "latest git refuses Debian" '[ $rc = 1 ] && [ ! -s "$T/calls" ]'

#@ shell-profile
reset; printf 'mine1\n\n# <--Febkosq8 .bashrc - start-->\nold\n# <--Febkosq8 .bashrc - end-->\nmine2\n' > "$B"; run shell-profile.sh; cp "$B" "$T/b1"; run shell-profile.sh
ok "shell profile" '[ $rc = 0 ] && cmp -s "$B" "$T/b1" && grep -q mine1 "$B" && grep -q mine2 "$B" && ! grep -q "^old$" "$B" && [ "$(grep -c "^# <--Febkosq8 .bashrc - start-->$" "$B")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 .bashrc - end-->$" "$B")" = 1 ]'

#@ shell-profile
reset; printf '# <--Febkosq8 .bashrc - start-->\nkeep me\n' > "$B"; run shell-profile.sh; ok "broken block refused" '[ $rc = 1 ] && grep -q "keep me" "$B"'

#@ git
reset; run git.sh --name 'A B' --email a@b.c --github-ssh; run git.sh --name 'A B' --email a@b.c --github-ssh
ok "git both addresses, no repeats" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global --get-all url.git@github.com:.insteadOf | wc -l)" -eq 2 ]'

#@ tailscale
reset; run tailscale.sh --routes 10.0.0.0/24,fd00::/64 --exit-node; ok "tailscale" '[ $rc = 0 ] && grep -q "advertise-routes=10.0.0.0/24,fd00::/64" "$T/calls" && [ -s "$T/root/etc/sysctl.d/99-tailscale.conf" ]'

#@ docker
reset; run docker.sh --user me; ok "docker" '[ $rc = 0 ] && grep -q "usermod -aG docker me" "$T/calls"'

#@ cloudflared
reset; mkdir -p "$T/root/usr/share/keyrings" "$T/root/etc/apt/sources.list.d"; run cloudflared.sh; ok "cloudflared" '[ $rc = 0 ]'

#@ vscode
reset; mkdir -p "$T/root/usr/share/keyrings" "$T/root/etc/apt/sources.list.d"; run vscode.sh; ok "vscode" '[ $rc = 0 ] && grep -q "Signed-By" "$T/root/etc/apt/sources.list.d/vscode.sources"'

#@ remote-desktop
reset; fake xfce4-session :; run remote-desktop.sh --user me --desktop xfce --interface eth0; ok "rdp needs firewall" '[ $rc = 1 ] && ! grep -q apt-get "$T/calls"'
fake ufw 'echo "ufw $*" >> '"$T"'/calls; [ "$1" != status ] || echo "Default: deny (incoming), allow (outgoing)"'; run remote-desktop.sh --user me --desktop xfce --interface eth0; ok "rdp" '[ $rc = 0 ] && grep -q "allow in on eth0 to any port 3389" "$T/calls" && grep -q "exec xfce4-session" "$T/root/home/me/.xsession"'

#@ remote-desktop
reset; fake xfce4-session :; touch "$T/flag.ufwon"; printf "ufw allow in on eth9 to any port 3389 proto tcp comment 'Remote Desktop over eth9'\nufw allow in on eth0 to any port 3389 proto tcp comment 'Remote Desktop over eth0'\n" > "$T/flag.added"; run remote-desktop.sh --user me --desktop xfce --interface eth0; ok "rdp removes old interface rule" '[ $rc = 0 ] && grep -q "^ufw delete allow in on eth9 to any port 3389 proto tcp$" "$T/calls" && ! grep -q "delete allow in on eth0" "$T/calls"'

#@ node
reset; nodefake; N="$T/root/home/me"; printf 'mine\n' > "$N/.bashrc"; : > "$N/.zshrc"; run node.sh --node-version 24 --pnpm; cp "$N/.bashrc" "$T/b1"; run node.sh --node-version 24 --pnpm
ok "node block, twice" '[ $rc = 0 ] && cmp -s "$N/.bashrc" "$T/b1" && [ "$(grep -c "^# <--Febkosq8 node - start-->$" "$N/.bashrc")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 node - end-->$" "$N/.bashrc")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 node - start-->$" "$N/.zshrc")" = 1 ] && grep -q "^mine$" "$N/.bashrc" && grep -q "npm install -g pnpm" "$T/calls" && ! grep -q "libatomic" "$T/calls"'

#@ ubuntu-container
reset; pve; umask 077; run ubuntu-container.sh --defaults $P; umask 022
ok "container defaults" '[ $rc = 0 ] && [ "$(grep -E "^(create|exec) " "$T/umasks" | sort -u | tr "\n" " ")" = "create 0022 exec 0022 " ] && grep -q "pct create 100 local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst .*--rootfs local-lvm:8 .*ip=dhcp .*--unprivileged 1 --features nesting=1 --onboot 1 --ssh-public-keys" "$T/calls" && grep -q "pveam download local ubuntu-24.04" "$T/calls" && grep -q "pct start 100" "$T/calls"'
ok "container steps in order" '[ "$(grep -Eo "setup/[a-z0-9/-]+\.sh" "$T/calls" | tr "\n" " ")" = "setup/base-system.sh setup/create-user.sh setup/harden-ssh.sh setup/firewall.sh setup/fail2ban.sh setup/shell-profile.sh setup/login-messages.sh setup/ubuntu/quiet-messages.sh setup/ubuntu/auto-updates.sh " ]'
ok "container step options" 'grep -q "base-system.sh --defaults --timezone Europe/London" "$T/calls" && grep -q "create-user.sh --defaults --user me --copy-keys-from root$" "$T/calls" && grep -q "harden-ssh.sh --defaults --port 22 --user me" "$T/calls" && grep -q "runuser -u me -- env HOME=/home/me" "$T/calls"'
ok "container temp sudo only around the user step" '[ "$(awk "/NOPASSWD/ { print \"on\" } /rm -f .*99-ubuntu-container-setup/ { print \"off\" } /setup\/(fail2ban|shell-profile|login-messages)\.sh/ { print \"step\" }" "$T/calls" | tr "\n" " ")" = "step on step off step " ] && grep -q "ssh -p 22 me@10.0.0.5" "$T/out"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --docker --tailscale --pnpm --zsh --git-name 'A B' --git-email a@b.c --passwordless-sudo --skip firewall --skip fail2ban --cloudflared --latest-git
ok "container extras" '[ $rc = 0 ] && grep -q "nesting=1,keyctl=1" "$T/calls" && grep -q "pct set 100 --dev0 /dev/net/tun" "$T/calls" && grep -q "node.sh --defaults --pnpm$" "$T/calls" && grep -q "shell-profile.sh --defaults --default-zsh" "$T/calls" && grep -q "git.sh --defaults --name A B --email a@b.c" "$T/calls" && grep -q "passwordless-sudo" "$T/calls" && ! grep -Eq "firewall.sh|fail2ban.sh|99-ubuntu" "$T/calls" && grep -q tailscale.sh "$T/calls" && grep -q latest-git.sh "$T/calls" && grep -q cloudflared.sh "$T/calls"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --ip 192.168.1.50/24 --gateway 192.168.1.1 --vlan 20 --id 120 --privileged --docker --no-start-on-boot
ok "container fixed address" '[ $rc = 0 ] && grep -q "pct create 120 .*ip=192.168.1.50/24,gw=192.168.1.1,tag=20 .*--unprivileged 0 --features nesting=1 --onboot 0" "$T/calls"'

#@ ubuntu-container
for a in "--defaults --user me" "--defaults --user me --ssh-key-file $T/hostkey.pub --id 101" "--user me --ssh-key-file $T/hostkey.pub --cores badinput"; do reset; pve; run ubuntu-container.sh $a; ok "container refuses: $a" '[ $rc = 1 ] && ! grep -q "pct create" "$T/calls"'; done

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.shell-profile.sh"; run ubuntu-container.sh --defaults $P; ok "container temp sudo removed on failure" '[ $rc = 1 ] && grep -q "rm -f .*99-ubuntu-container-setup" "$T/calls"'

#@ ubuntu-container
reset; pve; fake sleep :; touch "$T/flag.nonet"; run ubuntu-container.sh --defaults $P; ok "container no network" '[ $rc = 1 ] && grep -q "no working network" "$T/out" && ! grep -q base-system "$T/calls"'

#@ firewall
reset; run firewall.sh; L="$S/$(ls "$S" | grep -E "^firewall-$NAMEPAT$")"; ok "state: one file per run, header and exit code" '[ $rc = 0 ] && [ "$(logs "$S" firewall)" = 1 ] && [ "$(sed -n 1p "$L")" = "Firewall setup" ] && [ "$(sed -n 2p "$L")" = "firewall.sh 1.1.0" ] && [ "$(sed -n 3p "$L")" = "https://github.com/febkosq8/utils-scripts" ] && grep -q "^Args: $" "$L" && grep -q "^User: me$" "$L" && grep -Eq "^Start: [0-9]{2}-[A-Z][a-z]{2}-[0-9]{4}_[0-9]{2}-[0-9]{2}-[0-9]{2}$" "$L" && grep -q "^Exit code: 0$" "$L" && grep -Eq "^End: [0-9]{2}-[A-Z][a-z]{2}-[0-9]{4}_" "$L" && grep -q "^Run time: " "$L"'
ok "state: folder 0700, file 0600" '[ "$(mode "$S")" = 0700 ] && [ "$(mode "$L")" = 0600 ]'
ok "state: holds every line shown on screen" '(while IFS= read -r l; do grep -Fqx -- "$l" "$L" || exit 1; done < "$T/out")'
ok "DEBUG only in the state file without --verbose" '! grep -q "\[DEBUG\]" "$T/out" && grep -q "\[DEBUG\] \[firewall\]" "$L"'
b=; first=; n=0
for f in $(cd "$SRC" && ls ./*.sh ubuntu/*.sh proxmox/*.sh); do
  c=$(awk '/^# Lines look like/ { x = 1 } x && !/^state_script=/ { print } /^state_end\(\)/ { e = 1 } e && /^}/ { exit }' "$SRC/$f"); [ -n "$c" ] || continue
  n=$((n+1)); first=${first:-$c}; [ "$c" = "$first" ] || b="$b $f"; done
# The question helpers, too, are copied into each script that needs them.
for h in can_ask find_problem check check_given ask check_yes ask_yes check_number choose tick tick_start tick_restore tick_rows tick_flip tick_keys check_tick_numbers tick_numbers github_name check_github github_fetch github_read ask_github key_users login_users interfaces_list in_range is_ipv4 is_ipv6 is_range remove_old_rules update_block; do
  [ "$(for f in "$SRC"/*.sh "$SRC"/*/*.sh; do awk -v h="$h() {" '$0 == h { e = 1 } e { print } e && /^}/ { exit }' "$f" | cksum; done | grep -v " 0$" | sort -u | wc -l)" -eq 1 ] || b="$b $h"; done
ok "state: the shared block is the same in all 18 scripts, and so are the helpers:$b" '[ -z "$b" ] && [ $n = 18 ]'

#@ base-system
reset; fake apt-get 'echo "apt-get said $*"'; run base-system.sh --timezone Europe/London; L="$S/$(readlink "$S/base-system-latest.log")"; ok "state: command output copied" '[ $rc = 0 ] && grep -q "^apt-get said .* update$" "$T/out" && grep -q "^apt-get said .* update$" "$L" && grep -q "^apt-get said .* install -y " "$L"'

#@ firewall
reset; run firewall.sh --interface nope; L="$S/$(readlink "$S/firewall-latest.log")"; ok "state: failed run records the code" '[ $rc = 1 ] && [ "$(logs "$S" firewall)" = 1 ] && grep -q "^Exit code: 1$" "$L" && grep -Eq "\[ERROR\] \[firewall\] .*nope" "$L" && grep -Eq "\[ERROR\] \[firewall\] Failed after [0-9]+s, exit code 1\.$" "$L" && tail -1 "$T/out" | grep -Eq "\[ERROR\] \[firewall\] Failed after [0-9]+s, exit code 1\.$"'

#@ git
reset; env -u SUDO_USER PATH="$TESTPATH" HOME="$T/root/home/me" dash "$T/scripts/git.sh" --name x >"$T/so" 2>"$T/se" </dev/null; ok "ERROR on stderr, the rest on stdout" 'grep -q "\[ERROR\] \[git\] Give your email" "$T/se" && ! grep -q "\[ERROR\]" "$T/so" && grep -q "\[INFO\] \[git\] State file" "$T/so" && ! grep -q "\[INFO\]" "$T/se"'

#@ firewall
reset; mkdir -p "$S"; for i in 0 1 2 3 4 5 6 7 8 9; do : > "$S/firewall-0${i}-Jan-2020_00-00-00.log"; touch -t 20200101000$i "$S/firewall-0${i}-Jan-2020_00-00-00.log"; done; touch -t 202001020000 "$S/firewall-00-Jan-2020_00-00-00.log"; run firewall.sh
ok "state: 11th file leaves the 10 newest by time" '[ $rc = 0 ] && [ "$(logs "$S" firewall)" = 10 ] && [ ! -e "$S/firewall-01-Jan-2020_00-00-00.log" ] && [ -e "$S/firewall-00-Jan-2020_00-00-00.log" ] && [ -e "$S/firewall-09-Jan-2020_00-00-00.log" ]'

#@ git
reset; fake id 'case "$*" in -u) echo 1000;; -un) echo me;; *) :;; esac'; run git.sh --name 'A B' --email a@b.c; ok "state: user run goes to XDG_STATE_HOME" '[ $rc = 0 ] && [ "$(logs "$T/xdg/febkosq8-utils-scripts" git)" = 1 ] && [ ! -e "$S" ] && [ "$(mode "$T/xdg/febkosq8-utils-scripts")" = 0700 ]'

#@ auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode
reset; b=
for n in auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode; do
  run $n.sh --help; [ $rc = 0 ] && grep -q "^Usage: $n.sh " "$T/out" || b="$b $n"; done
ok "--help on every script changes nothing:$b" '[ -z "$b" ] && [ ! -e "$S" ] && [ ! -e "$T/xdg" ] && [ ! -s "$T/calls" ]'

#@ firewall
reset; run firewall.sh --state-dir "$T/mystate"; ok "--state-dir puts the file there" '[ $rc = 0 ] && grep -Eq "^State file : $T/mystate/firewall-$NAMEPAT$" "$T/out" && [ -f "$(sed -n "s/^State file : //p" "$T/out")" ] && [ "$(logs "$T/mystate" firewall)" = 1 ] && [ -L "$T/mystate/firewall-latest.log" ] && [ ! -e "$S" ] && [ "$(mode "$T/mystate")" = 0700 ] && grep -q "State file: $T/mystate/firewall-" "$T/out"'

#@ firewall
reset; : > "$T/notadir"; run firewall.sh --state-dir "$T/notadir/x"; ok "--state-dir that cannot be written fails" '[ $rc = 1 ] && grep -Eq "\[ERROR\] \[firewall\] Cannot write state files to " "$T/out" && ! grep -q "ufw " "$T/calls"'

#@ firewall
for m in 1777; do reset; rm -rf "$T/d"; mkdir "$T/d"; chmod $m "$T/d"; run firewall.sh --state-dir "$T/d"
ok "C existing folder keeps $m, file 0600" '[ $rc = 0 ] && [ "$(mode "$T/d")" = $m ] && [ "$(mode "$T"/d/firewall-[0-9]*)" = 0600 ]'; done

#@ git
reset; rm -rf "$T/d"; mkdir "$T/d"; rm "$T/bin/sleep"
for i in 1 2 3; do env -u SUDO_USER PATH="$TESTPATH" HOME="$T/root/home/me" dash "$T/scripts/git.sh" --name A --email a@b.c --state-dir "$T/d" >"$T/o$i" 2>&1 </dev/null & done; wait; cat "$T"/o[123] > "$T/out"
ok "E three at once: 3 files, 1 footer each, all 0600" '[ "$(logs "$T/d" git)" = 3 ] && [ "$(grep -c "^Exit code: " "$T"/d/git-[0-9]*.log | grep -c ":1$")" = 3 ] && [ "$(for f in "$T"/d/git-[0-9]*.log; do mode "$f"; done | sort -u)" = 0600 ]'

#@ git
k=link; reset; rm "$T/bin/sleep"; rm -rf "$T/d" "$T/missing"; mkdir "$T/d"; echo keep > "$T/victim"; block mk_$k; before=$(ls "$T/d"); run $G --state-dir "$T/d"; new=$(readlink "$T/d/git-latest.log")
ok "E name taken by $k: untouched, next second used" '[ $rc = 0 ] && [ "$(cat "$T/victim")" = keep ] && [ ! -e "$T/missing" ] && [ -f "$T/d/$new" ] && [ ! -L "$T/d/$new" ] && ! echo "$before" | grep -Fqx "$new"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P $O --state-dir "$T/c s"
ok "D root steps get --state-dir, user steps do not" '[ $rc = 0 ] && [ "$(grep -c "setup/.*--state-dir $T/c s" "$T/calls")" = 9 ] && [ "$(grep -Ec "setup/(shell-profile|git|node)\.sh" "$T/calls")" = 3 ] && ! grep -E "setup/(shell-profile|git|node)\.sh" "$T/calls" | grep -q state-dir'

#@ base-system
reset; rm -f "$T/bin"/*; : > "$T/out"
for c in apt apt-get dnf pacman ufw systemctl sudo sshd useradd usermod passwd docker curl install; do ! PATH="$TESTPATH" type -P "$c" >> "$T/out"; done
ok "no real system command can be reached" '[ ! -s "$T/out" ]'

#@ firewall
reset; run firewall.sh
ok "firewall blocks incoming, before it turns on" '[ $rc = 0 ] && [ "$(at "ufw default deny incoming")" -lt "$(at "ufw --force enable")" ] && [ "$(at "ufw default allow outgoing")" -lt "$(at "ufw --force enable")" ] && [ "$(grep -c "^ufw default " "$T/calls")" = 2 ]'
ok "firewall opens SSH for TCP only, starts at boot" 'grep -qx "ufw allow in on eth0 to any port 22 proto tcp comment SSH over eth0 on port 22" "$T/calls" && grep -qx "systemctl enable --quiet ufw.service" "$T/calls"'

#@ harden-ssh
reset; run harden-ssh.sh --port 2222 --user me
b=; for l in 'PermitRootLogin no' 'PermitEmptyPasswords no' 'PubkeyAuthentication yes' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'X11Forwarding no' 'MaxAuthTries 3' 'AllowUsers me'; do grep -qx "$l" "$C" || b="$b, $l"; done
ok "harden sets every option. Missing: ${b#, }" '[ -z "$b" ]'
ok "sshd accepts the file harden writes" '"$T/bin/sshd" -t'

#@ harden-ssh
for l in 'PermitRootLogin yes' 'PasswordAuthentication yes' 'KbdInteractiveAuthentication yes'; do
    reset; echo "$l" > "$T/new"; cat "$T/root/etc/ssh/sshd_config" >> "$T/new"; cp "$T/new" "$T/root/etc/ssh/sshd_config"; run harden-ssh.sh --port 2222 --user me
    ok "harden refuses an earlier line: $l" '[ $rc = 1 ] && [ ! -f "$C" ] && grep -q "Another SSH setting overrides" "$T/out" && ! grep -q restart "$T/calls"'; done

#@ fail2ban
reset; run fail2ban.sh; b=
for l in 'enabled = true' 'port = 22' 'backend = systemd' 'ignoreip = 127.0.0.1/8 ::1 100.64.0.0/10' 'bantime = 1h' 'findtime = 10m' 'maxretry = 3' 'banaction = nftables-multiport'; do grep -qxF "$l" "$F" || b="$b, $l"; done
ok "fail2ban sets every option. Missing: ${b#, }" '[ -z "$b" ]'
ok "fail2ban starts now and at boot" 'grep -qx "systemctl enable --quiet fail2ban" "$T/calls" && grep -qx "systemctl restart fail2ban" "$T/calls"'

#@ remote-desktop
reset; fake xfce4-session :; touch "$T/flag.ufwon"; run remote-desktop.sh --user me --desktop xfce --interface eth0
ok "rdp opens TCP on one interface only" '[ $rc = 0 ] && [ "$(grep "^ufw .*allow" "$T/calls")" = "ufw allow in on eth0 to any port 3389 proto tcp comment Remote Desktop over eth0" ]'
fake ufw 'echo "ufw $*" >> "$TD/calls"; [ "$1" != status ] || echo "Default: allow (incoming), allow (outgoing)"'; : > "$T/calls"; run remote-desktop.sh --user me --desktop xfce --interface eth0
ok "rdp refuses a firewall that allows incoming" '[ $rc = 1 ] && ! grep -Eq "ufw allow|apt-get" "$T/calls"'

#@ create-user
reset; mkdir -p "$T/root/home/new/.ssh"; echo "ssh-ed25519 AAAAold old" > "$K"; chmod 666 "$K"; fake install 'echo "install $*" >> "$TD/calls"; exec "$STORE/bin/install" "$@"'; run create-user.sh --user new --copy-keys-from ubuntu
ok "create user keeps the keys that were there" '[ $rc = 0 ] && [ "$(wc -l < "$K")" -eq 3 ] && grep -qx "ssh-ed25519 AAAAold old" "$K"'
ok "create user: file modes" '[ "$(mode "$T/root/home/new/.ssh")" = 0700 ] && [ "$(mode "$K")" = 0600 ] && [ "$(mode "$T/root/etc/sudoers.d/90-new")" = 0440 ]'
ok "create user: file owners" 'grep -q "^install -d -m 700 -o new -g grp .*/new/.ssh$" "$T/calls" && grep -q "^install -m 600 -o new -g grp .*/authorized_keys$" "$T/calls" && grep -q "^install -m 440 -o root -g root .*/90-new$" "$T/calls"'

#@ create-user
reset; fake visudo 'exit 1'; run create-user.sh --user new; ok "create user: bad sudo rule not installed" '[ $rc = 1 ] && [ ! -e "$T/root/etc/sudoers.d/90-new" ]'
reset; run create-user.sh --user root; ok "create user refuses root" '[ $rc = 1 ] && [ ! -s "$T/calls" ]'

#@ harden-ssh
reset; typed harden-ssh.sh $'99999|2222| \e[B '; ok "ask: harden, bad port asked again" 'grep -q "ERROR.*Not a valid port: 99999" "$T/out" && [ $rc = 0 ] && grep -q "^AllowUsers me ubuntu$" "$C" && grep -q "^Port 2222" "$C"'

#@ create-user
reset; mkdir -p "$T/root/home/new"; typed create-user.sh '||' --user new; ok "ask: create user, no is the default" '[ $rc = 0 ] && ! grep -q NOPASSWD "$T/root/etc/sudoers.d/90-new"'

#@ firewall
reset; touch "$T/flag.ts"; typed firewall.sh ' |dawda|y'; ok "ask: firewall, unticked with keys" 'grep -q "ERROR.*y for yes" "$T/out" && [ $rc = 0 ] && ! grep -q "allow in on eth0 to" "$T/calls" && grep -q "route allow" "$T/calls"'

#@ firewall
reset; typed firewall.sh $'\x03'; ok "ask: Ctrl-C in a checkbox list puts the terminal back" '[ $rc = 1 ] && grep -q "^TTY SAME" "$T/out" && grep -qF "[?25h" "$T/out" && ! grep -q ufw "$T/calls"'
reset; TERM=dumb typed firewall.sh '9|1 2|'; ok "ask: firewall, numbers on a simple terminal" '[ $rc = 0 ] && grep -q "ERROR.*numbers from 1 to 2" "$T/out" && ! grep -q "allow in on eth0" "$T/calls" && grep -q "allow in on eth1" "$T/calls"'

#@ tailscale
# A slow copy to the state file must not let a question overtake what was printed before it.
reset; slowtee 0.3; typed tailscale.sh '10.0.0.0/33|10.0.0.0/24,fd00::/129|10.0.0.0/24|y|y'; ok "ask: tailscale, slow copy" '[ $rc = 0 ] && [ "$(grep -Ec "ERROR.*range: (10.0.0.0/33|fd00::/129)\." "$T/out")" = 2 ] && grep -q "accept-routes=true" "$T/calls"'

#@ shell-profile
reset; typed shell-profile.sh 'y|y'; ok "ask: shell" '[ $rc = 0 ] && [ -s "$T/root/home/me/.zshrc" ] && grep -q "usermod -s" "$T/calls"'

#@ git
reset; typed git.sh '|A B|dwa|a@b.c|y'; ok "ask: git" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global user.name)" = "A B" ]'

#@ ubuntu-container
reset; pve; typed ubuntu-container.sh "101||web|9|1|1||badinput|4|||2||192.168.1.9/24||192.168.1.1|dawda|||me|"$'\e[B ||'" |$T/hostkey.pub|||2222|"$'\e[B \e[B\e[B '"|Alex||a@b.c|"
ok "ask: container, bad answers asked again" '[ $rc = 0 ] && [ "$(grep -Ec "\[ERROR\].*(101 is already|from 1 to 2, not: 9|cores: badinput|needs a gateway|not: dawda|needs an SSH key|needs an email)" "$T/out")" = 7 ]'
ok "ask: container, numbers and ticks used" 'grep -q "pct create 100 local:vztmpl/ubuntu-24.04.*--hostname web .*--cores 4 .*--rootfs local:8 --net0 name=eth0,bridge=vmbr1,ip=192.168.1.9/24,gw=192.168.1.1 --unprivileged 1" "$T/calls" && [ "$(grep -Eo "setup/[a-z0-9/-]+\.sh" "$T/calls" | sed "s#.*/##" | tr "\n" " ")" = "base-system.sh create-user.sh git.sh harden-ssh.sh fail2ban.sh shell-profile.sh docker.sh node.sh login-messages.sh quiet-messages.sh auto-updates.sh " ] && grep -q "node.sh --defaults --pnpm$" "$T/calls" && grep -q "harden-ssh.sh --defaults --port 2222" "$T/calls" && grep -q "git.sh --defaults --name Alex" "$T/calls" && grep -q "passwd me" "$T/calls"'
# The questions take a while, so a time taken after them would not match the state file's name.
note_args > "$T/a1"; made=$(sed -n 's/^<div>Made \(.*\) by .*/\1/p' "$T/note" | tr ' :' '_-')
ok "note: every answer is in the command, and the time is the state file's" '[ "$(paste -sd " " "$T/a1")" = "<--defaults> <--user> <me> <--hostname> <web> <--ubuntu> <24.04> <--template-storage> <local> <--storage> <local> <--disk> <8> <--cores> <4> <--memory> <2048> <--swap> <512> <--bridge> <vmbr1> <--ip> <192.168.1.9/24> <--gateway> <192.168.1.1> <--start-on-boot> <--ssh-key-file> <$T/hostkey.pub> <--timezone> <Europe/London> <--ssh-port> <2222> <--skip> <firewall> <--docker> <--node> <--pnpm> <--git-name> <Alex> <--git-email> <a@b.c>" ] && [ -f "$S/ubuntu-container-$made.log" ]'

#@ ubuntu-container
reset; pve; printf '%s\n' "$PUBKEY" > "$T/github"; run ubuntu-container.sh --defaults --user me --github-keys https://github.com/some-name/
ok "container GitHub keys: passed on, read once, in the note" '[ $rc = 0 ] && [ "$(cut -d" " -f1,2 "$T/ctkeys")" = "$(echo "$PUBKEY" | cut -d" " -f1,2)" ] && [ "$(grep -c "^https://github.com/some-name.keys$" "$T/calls")" = 1 ] && grep -q "create-user.sh --defaults --user me --copy-keys-from root$" "$T/calls" && grep -q harden-ssh.sh "$T/calls" && grep -q -e "--github-keys some-name " "$T/note"'

#@ create-user
reset; mkdir -p "$T/root/home/new/.ssh"; ssh-keygen -q -t ed25519 -N '' -C x -f "$T/k2" <<< y >/dev/null; printf '%s\n\n# mine\n' "$PUBKEY" > "$K"
{ cat "$T/k2.pub"; echo "$PUBKEY"; echo "command=\"x\" $PUBKEY"; echo 'ssh-ed25519 AAAAbad x'; } > "$T/github"
printf '%s\n\n# mine\n# <--Febkosq8 GitHub keys - start-->\n%s github.com/some-name\n# <--Febkosq8 GitHub keys - end-->\n' "$PUBKEY" "$(cut -d" " -f1,2 "$T/k2.pub")" > "$T/want"
run create-user.sh --user new --github-keys @some-name; cp "$K" "$T/k3"; run create-user.sh --user new --github-keys github.com/some-name.keys
ok "GitHub keys: block, own lines kept, bad lines dropped, rerun the same" '[ $rc = 0 ] && cmp "$K" "$T/k3" && cmp "$K" "$T/want" && [ "$(mode "$K")" = 0600 ] && grep -q "Left out 2 lines" "$T/out" && grep -q "$(ssh-keygen -lf "$T/k2.pub" | cut -d" " -f2)" "$T/out"'
echo '<html>junk</html>' > "$T/github"; run create-user.sh --user new --github-keys some-name; ok "GitHub keys: an answer that is not keys is refused" '[ $rc = 1 ] && grep -q "not keys" "$T/out" && cmp "$K" "$T/k3"'
printf 404 > "$T/flag.http"; run create-user.sh --user new --github-keys some-name; ok "GitHub keys: no such account keeps the old keys" '[ $rc = 1 ] && grep -q "no account called some-name" "$T/out" && cmp "$K" "$T/k3"'

#@ ubuntu-container
reset; pve; mkdir "$T/k s"; cp "$T/hostkey.pub" "$T/k s/it's.pub"
run ubuntu-container.sh --defaults --user me --ssh-key-file "$T/k s/it's.pub" --git-name "O'Neil \`B\` \$X 5%41" --git-email a@b.c --docker --pm2 --skip fail2ban --ssh-port 2222 --passwordless-sudo --state-dir "$T/c <&s"
note_rows
ok "note: script, result and details" '[ $rc = 0 ] && grep -q "Setup is running</h4>" "$T/note-first" && grep -q "<td>not ready yet</td>" "$T/note-first" && grep -q "good\"></i> Setup finished</h4>" "$T/note" && grep -q "<a href=\"https://github.com/febkosq8/utils-scripts\">ubuntu-container.sh</a> 1\.1\.0</div>$" "$T/note" && ! grep -q AAAA "$T/note" && grep -qx "SSH: <code>ssh -p 2222 me@10.0.0.5</code> (from DHCP, can change)" "$T/rows" && grep -qx "Steps skipped: fail2ban" "$T/rows" && grep -qx "Extras: git, docker, node, pm2" "$T/rows" && grep -qx "Steps done: base-system, create-user, git, harden-ssh, firewall, shell-profile, docker, node, login-messages, quiet-messages, auto-updates" "$T/rows" && ! grep -q NOPASSWD "$T/calls" && grep -qx "Privileged: no" "$T/rows" && grep -qx "Sudo: no password needed" "$T/rows" && grep -q "pct enter 100" "$T/rows" && grep -q "^On the host: <samp>$T/c &lt;&amp;s/ubuntu-container-" "$T/rows" && grep -q "^In the container: .*<br><samp>/home/me/.local/state/" "$T/rows"'
note_args > "$T/a1"
ok "note: command has every option, no ID, no random host name" '[ "$(paste -sd " " "$T/a1")" = "<--defaults> <--user> <me> <--ubuntu> <24.04> <--template-storage> <local> <--storage> <local-lvm> <--disk> <8> <--cores> <2> <--memory> <2048> <--swap> <512> <--bridge> <vmbr0> <--ip> <dhcp> <--start-on-boot> <--ssh-key-file> <$T/k s/it'"'"'s.pub> <--passwordless-sudo> <--timezone> <Europe/London> <--ssh-port> <2222> <--skip> <fail2ban> <--docker> <--node> <--pm2> <--git-name> <O'"'"'Neil \`B\` \$X 5%41> <--git-email> <a@b.c> <--state-dir> <$T/c <&s>" ]'

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.firewall.sh"; run ubuntu-container.sh --defaults $P; note_rows
ok "container failed step stops, named in the note" '[ $rc = 1 ] && grep -q "pct destroy 100" "$T/out" && ! grep -q fail2ban.sh "$T/calls" && grep -q "critical\"></i> Setup stopped at firewall</h4>" "$T/note" && grep -q "^SSH: .*(may not work yet)$" "$T/rows" && grep -qx "Steps done: base-system, create-user, harden-ssh" "$T/rows" && grep -qx "Steps skipped: none" "$T/rows"'

#@ ubuntu-container
reset; pve; touch "$T/flag.nonote"; run ubuntu-container.sh --defaults $P; ok "note: failed write only warns" '[ $rc = 0 ] && grep -q "\[WARN\].*Could not write the note of container 100" "$T/out" && grep -q "is ready at 10.0.0.5" "$T/out"'

#@ ubuntu-container
reset; pve; touch "$T/flag.nocreate"; run ubuntu-container.sh --defaults $P; ok "note: none when Proxmox made no container" '[ $rc = 1 ] && grep -q "pct create" "$T/calls" && ! grep -q "description" "$T/calls"'

#@ shell-profile node
reset; nodefake; N="$T/root/home/me"; printf 'mine1\n\n\nmine2\n\n' > "$N/.bashrc"; run shell-profile.sh --zsh; run node.sh --node-version 24; echo mine3 >> "$N/.bashrc"; cp "$N/.bashrc" "$T/b1"; cp "$N/.zshrc" "$T/z1"
for i in 1 2 3; do run shell-profile.sh --zsh; run node.sh --node-version 24; done
ok "both blocks: three reruns change no byte" '[ $rc = 0 ] && cmp "$N/.bashrc" "$T/b1" && cmp "$N/.zshrc" "$T/z1" && [ "$(grep -c "Febkosq8 .* - start-->$" "$T/b1")" = 2 ]'

#@ add-keys
reset; A="$T/root/home/me/.ssh/authorized_keys"; printf 'ssh-ed25519 AAAAone one\nssh-ed25519 AAAAtwo two\n' > "$T/keys"; printf 'ssh-rsa AAAAown own\n' > "$A"; run add-keys.sh; echo 'ssh-rsa AAAAlate late' >> "$A"; sed 's/Last sync.*//' "$A" > "$T/a1"
for i in 1 2 3; do run add-keys.sh; done; sed 's/Last sync.*//' "$A" > "$T/a2"
ok "add-keys: three reruns change no byte, other keys kept" '[ $rc = 0 ] && cmp "$T/a1" "$T/a2" && [ "$(grep -c "^ssh-.* AAAA" "$A")" = 4 ] && [ "$(mode "$A")" = 0600 ]'

#@ ubuntu-container
# The slow copy checks that the summary is on the screen before the question about it. The delay
# is long because the script checks a lot before the summary, and the copy must still be late by then.
reset; pve; slowtee 3; typed ubuntu-container.sh "||n" $P --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --add-keys --passwordless-sudo --timezone Europe/London --skip shell-profile --ssh-port 22 --tailscale --docker --node --pnpm --pm2 --cloudflared --latest-git --git-name a --git-email a@b.c; ok "ask: container, only the confirm" '[ $rc = 1 ] && sed "/Create the container/q" "$T/out" | grep -q "^  Extras " && grep -q "Nothing was created" "$T/out" && ! grep -q "pct create" "$T/calls" && [ "$(grep -c "): $" "$T/out")" -le 1 ]'
