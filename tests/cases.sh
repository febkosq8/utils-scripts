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
stamp_at() { if [ "$bsd" = 1 ]; then LC_ALL=C date -r "$1" +%d%b%Y_%H-%M-%S; else LC_ALL=C date -d "@$1" +%d%b%Y_%H-%M-%S; fi; }
# Edits a file in place. BSD sed needs an empty suffix after -i.
sedi() { if [ "$bsd" = 1 ]; then sed -i '' "$@"; else sed -i "$@"; fi; }

# A fake command writes $TD, the temp folder of the part that runs it, so one copy of the file
# works for every part. That matters on macOS: the first run of a NEW program file costs about
# a tenth of a second there, so the fakes are written once per test run into $STORE and every
# part hard-links them in. Links share the file, so fake() unlinks before it writes.
BIN=$STORE/bin
fake() { rm -f "$BIN/$1"; printf '#!/bin/bash\n%s\n' "$2" > "$BIN/$1"; chmod +x "$BIN/$1"; }

# The only real commands a script under test can reach, linked by name into $STORE/tools. Never put
# /usr/bin on TESTPATH: a case that removes a fake, such as apt-get, would run the real one on Linux.
TOOLS='awk basename bash cat chmod cmp cp cut dash date dirname env git grep head ln ls mkdir mkfifo mktemp mv od paste readlink rm sed sh sleep sort tail tee touch tr true uname wc zsh'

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
    fake getent 'if [ "$1" = passwd ]; then echo "$2:x:1:1::$TD/root/home/$2:/bin/sh"; else echo "$2:x:9:"; fi'
    fake sshd "$SSHD"' "$@" -f "$TD/root/etc/ssh/sshd_config"'
    fake install 'a=(); while [ $# -gt 0 ]; do case $1 in -o|-g) shift 2;; -D) shift;; *) a+=("$1"); shift;; esac; done; '"$INSTALL"' "${a[@]}"'
    fake systemctl 'echo "systemctl $*" >> "$TD/calls"; case "$*" in "is-enabled --quiet ssh.socket") [ -f "$TD/flag.socket" ];; esac'
    fake ss '[ -f "$TD/flag.dead" ] || echo LISTEN'
    # A short real sleep, not ":": the scripts wait a second for a free state-file name, and a
    # no-op sleep turns that wait into a spin that starts a "date" process per round.
    fake sleep 'exec '"$SLEEP"' 0.25'
    fake ip 'case "$*" in "route show default") echo "default via 1.1.1.1 dev eth0@if5 proto dhcp";; *tailscale0) [ -f "$TD/flag.ts" ];; *nope*) exit 1;; esac'
    fake runuser 'echo "runuser $*" >> "$TD/calls"; cat >/dev/null'
    fake visudo ':'; fake passwd 'echo "$2 P x"'
    fake pro 'echo "pro $*" >> "$TD/calls"'
    fake timedatectl 'echo "timedatectl $*" >> "$TD/calls"; case "$1" in list-timezones) echo Europe/London;; show) echo no;; esac'
    fake systemd-detect-virt 'exit 1'
    fake curl 'o=; while [ $# -gt 0 ]; do case $1 in -o) o=$2; shift 2;; http*) u=$1; shift;; *) shift;; esac; done; f='"$SRC"'/${u##*/}; [ -f "$f" ] || f=/dev/null; case $u in */ssh/add-keys.sh) echo x > "$o";; *) cat "$f" > "$o";; esac'
    # BSD sed needs an empty suffix after -i; GNU sed takes "-i" on its own, so it needs no fake.
    [ "$bsd" = 1 ] && fake sed 'if [ "$1" = -i ]; then shift; '"$SED"' -i "" "$@"; else '"$SED"' "$@"; fi'
    for c in apt-get useradd usermod ufw fail2ban-client apt-config tailscale sysctl sudo docker cloudflared debconf-set-selections add-apt-repository; do fake $c "echo \"$c \$*\" >> \$TD/calls"; done
    fake ufw 'echo "ufw $*" >> "$TD/calls"; [ "$*" != "show added" ] || cat "$TD/flag.added" 2>/dev/null; [ "$1" != status ] || [ ! -f "$TD/flag.ufwon" ] || echo "Default: deny (incoming), allow (outgoing)"; true'
    # The Proxmox fakes replace some of the ones above, so they live in their own folder.
    BIN=$STORE/bin-pve
    fake pct 'echo "pct $*" >> "$TD/calls"; [ "$1" = exec ] || exit 0; shift 3; [ "$1" != env ] || shift 6; case $1 in getent) if [ "$2" = passwd ]; then echo "$3:x:1000:1000::/home/$3:/bin/bash"; else [ ! -f "$TD/flag.nonet" ]; fi;; hostname) echo 10.0.0.5;; *) for a; do case $a in https://*) [ ! -f "$TD/flag.fail.${a##*/}" ] || exit 1;; esac; done;; esac'
    fake pveam 'case $1 in available) printf "system ubuntu-22.04-standard_22.04-1_amd64.tar.zst\nsystem ubuntu-24.04-standard_24.04-2_amd64.tar.zst\nsystem ubuntu-24.10-standard_24.10-1_amd64.tar.zst\nsystem debian-12-standard_12.7-1_amd64.tar.zst\n";; list) [ ! -f "$TD/flag.tpl" ] || echo "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst 100MB";; *) echo "pveam $*" >> "$TD/calls";; esac'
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
for f in $(cd "$SRC" && ls ./*.sh ubuntu/*.sh proxmox/*.sh); do
    sed -E "s#(^|[^A-Za-z.])/(etc|run|usr/share|var/log)/#\1$T/root/\2/#g; s#mkdir -p /run#mkdir -p $T/root/run#" "$SRC/$f" > "$T/scripts/$(basename "$f")"
done
BIN=$T/bin

reset() {
    rm -rf "${T:?}/root" "$T/bin" "$T/xdg"
    mkdir "$T/bin"; ln "$STORE/bin"/* "$T/bin"/
    mkdir -p "$T"/root/etc/{ssh/sshd_config.d,apt/apt.conf.d,systemd/system,sudoers.d,fail2ban/jail.d,sysctl.d,pam.d} "$T/root/run" "$T"/root/home/{me,ubuntu}/.ssh
    : > "$T/calls"; rm -f "$T"/flag.*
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
NAMEPAT='[0-9]{2}[A-Z][a-z]{2}[0-9]{4}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.log'
LINEPAT='^\[[0-9]{2}:[0-9]{2}:[0-9]{2}\] \[(INFO|SUCCESS|WARN|ERROR|DEBUG)\] \['
logs() { ls "$1" 2>/dev/null | grep -Ec "^$2-$NAMEPAT$"; }
nodefake() { mkdir -p "$T/root/home/me/.nvm" "$T/nodebin"; echo 'nvm() { [ "$1" != which ] || echo '"$T"'/nodebin/node; }' > "$T/root/home/me/.nvm/nvm.sh"; ln -f "$STORE/nodebin"/* "$T/nodebin"/; }
# Puts the Proxmox fakes in place, over the ones reset() linked in.
pve() { ln -f "$STORE/bin-pve"/* "$T/bin"/; P="--user me --ssh-key-file $T/hostkey.pub"; }
G="git.sh --name A --email a@b.c"
O="--docker --node --git-name A --git-email a@b.c"
# Puts something at the state-file names of the next 6 seconds, so a run has to look for a free one.
block() { now=$(date +%s); for i in 0 1 2 3 4 5; do eval "$1 \"\$T/d/git-$(stamp_at $((now+i))).log\""; done; }
mk_link() { ln -s "$T/victim" "$1"; }; mk_dang() { ln -s "$T/missing" "$1"; }; mk_fifo() { mkfifo "$1"; }
mk_file() { echo keep > "$1"; }; mk_null() { ln -s /dev/null "$1"; }; mk_dir() { mkdir "$1"; }

# ---- cases ----

#@ harden-ssh
reset; run harden-ssh.sh --port 2222 --user me
ok "harden works" '[ $rc = 0 ] && grep -q "^Port 2222" "$C" && grep -q "restart ssh.service" "$T/calls"'
ok "harden beats cloud-init password line" '"$T/bin/sshd" -T | grep -qi "^passwordauthentication no"'
run harden-ssh.sh --port 2222 --user me --user ubuntu; ok "harden again, two users" '[ $rc = 0 ] && grep -q "^AllowUsers me ubuntu$" "$C"'
cp "$C" "$T/before"; touch "$T/flag.dead"; run harden-ssh.sh --port 3333 --user me
ok "dead port brings old settings back" '[ $rc = 1 ] && cmp -s "$C" "$T/before" && grep -q "old settings are back" "$T/out"'

#@ harden-ssh
reset; touch "$T/flag.dead"; run harden-ssh.sh --port 3333 --user me; ok "dead port, first run, file removed" '[ $rc = 1 ] && [ ! -f "$C" ]'

#@ harden-ssh
reset; touch "$T/flag.socket"; run harden-ssh.sh --port 2222 --user me; ok "socket systems" '[ $rc = 0 ] && grep -q "stop ssh.service" "$T/calls" && grep -q "restart ssh.socket" "$T/calls"'

#@ harden-ssh
reset; echo 'BadOption yes' > "$T/root/etc/ssh/sshd_config.d/60-x.conf"; run harden-ssh.sh --port 2222 --user me; ok "invalid config undone" '[ $rc = 1 ] && [ ! -f "$C" ] && ! grep -q restart "$T/calls"'

#@ harden-ssh
reset; echo 'Port 22' >> "$T/root/etc/ssh/sshd_config"; run harden-ssh.sh --port 2222 --user me; ok "other Port line refused" '[ $rc = 1 ] && [ ! -f "$C" ] && grep -q "already sets port 22" "$T/out"'

#@ harden-ssh
reset; echo 'Port 2222' >> "$T/root/etc/ssh/sshd_config"; run harden-ssh.sh --port 2222 --user me; ok "same Port line accepted" '[ $rc = 0 ] && [ "$("$T/bin/sshd" -T | grep -ci "^port ")" = 1 ]'

#@ harden-ssh
reset; : > "$T/root/home/me/.ssh/authorized_keys"; run harden-ssh.sh --port 2222 --user me; ok "no key refused" '[ $rc = 1 ] && [ ! -f "$C" ]'

#@ harden-ssh
reset; fake ufw 'printf "Status: active\n22/tcp on eth0 ALLOW IN Anywhere\n"'; run harden-ssh.sh --port 2222 --user me; ok "blocked by ufw refused" '[ $rc = 1 ] && [ ! -f "$C" ]'
fake ufw 'printf "Status: active\n2222/tcp on eth0          ALLOW IN    Anywhere\n"'; run harden-ssh.sh --port 2222 --user me; ok "allowed by ufw accepted" '[ $rc = 0 ]'

#@ harden-ssh
for a in '--port 0 --user me' '--port 70000 --user me' '--port x --user me' '--user me'; do reset; run harden-ssh.sh $a; ok "harden refuses: $a" '[ $rc = 1 ] && [ ! -f "$C" ] && [ ! -s "$T/calls" ]'; done

#@ harden-ssh
for a in '--port 22' '--port 22 --user root' '--port 22 --user nobody2' '--bad'; do reset; run harden-ssh.sh $a; ok "harden refuses: $a" '[ $rc = 1 ] && [ ! -f "$C" ] && [ ! -s "$T/calls" ]'; done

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
reset; run firewall.sh --interface nope; ok "bad interface refused" '[ $rc = 1 ] && ! grep -q ufw "$T/calls"'

#@ firewall
reset; run firewall.sh --forward-tailscale; ok "forward without tailscale refused" '[ $rc = 1 ] && ! grep -q ufw "$T/calls"'

#@ firewall
reset; fake firewall-cmd ':'; run firewall.sh; ok "firewalld clash refused" '[ $rc = 1 ] && ! grep -q ufw "$T/calls"'

#@ fail2ban
reset; run fail2ban.sh --ignore 192.168.1.0/24 --ignore fd00::/8; ok "fail2ban" '[ $rc = 0 ] && grep -q "^port = 22$" "$F" && grep -q "100.64.0.0/10 192.168.1.0/24 fd00::/8$" "$F"'
run fail2ban.sh --ignore 'abc'; ok "fail2ban bad address" '[ $rc = 1 ]'

#@ fail2ban
reset; fake fail2ban-client '[ "$1" != -t ]'; run fail2ban.sh; ok "fail2ban bad config undone" '[ $rc = 1 ] && [ ! -f "$F" ]'

#@ create-user
reset; mkdir -p "$T/root/home/new"; run create-user.sh --user new --copy-keys-from ubuntu --add-keys --passwordless-sudo
ok "create user" '[ $rc = 0 ] && [ "$(wc -l < "$K")" -eq 2 ] && grep -q "NOPASSWD: ALL" "$T/root/etc/sudoers.d/90-new" && grep -q "runuser -u new" "$T/calls"'
run create-user.sh --user new --copy-keys-from ubuntu; ok "again: no double keys, sudo asks" '[ $rc = 0 ] && [ "$(wc -l < "$K")" -eq 2 ] && ! grep -q NOPASSWD "$T/root/etc/sudoers.d/90-new"'
fake passwd 'echo "$2 L x"'; run create-user.sh --user new; ok "no password warned" 'grep -Eq "has no password|Choose a password" "$T/out"'

#@ create-user
reset; run create-user.sh --user 'a b'; ok "bad name refused" '[ $rc = 1 ] && [ ! -s "$T/calls" ]'

#@ base-system
reset; run base-system.sh --timezone Europe/London; ok "base" '[ $rc = 0 ] && grep -q "full-upgrade" "$T/calls" && grep -q "set-ntp true" "$T/calls" && grep -q "set-timezone Europe/London" "$T/calls"'

#@ base-system
reset; run base-system.sh --timezone Mars/Base; ok "bad zone refused" '[ $rc = 1 ] && ! grep -q apt-get "$T/calls"'

#@ base-system firewall fail2ban
for p in dnf pacman; do reset; rm "$T/bin/apt-get"; fake $p "echo \"$p \$*\" >> $T/calls"; run base-system.sh; ok "base on $p" '[ $rc = 0 ] && grep -q "^$p " "$T/calls"'; run firewall.sh; ok "firewall on $p" '[ $rc = 0 ]'; run fail2ban.sh; ok "fail2ban on $p" '[ $rc = 0 ] && grep -q "^$p .*fail2ban" "$T/calls"'; done

#@ base-system
reset; rm "$T/bin/apt-get"; run base-system.sh; ok "no package manager" '[ $rc = 1 ]'

#@ login-messages
reset; echo old > "$T/root/etc/ssh/sshrc"; run login-messages.sh; ok "login messages" '[ $rc = 0 ] && ls "$T"/root/etc/ssh/sshrc.*.bak >/dev/null && "$T/bin/sshd" -T | grep -qi "^banner .*login-banner.txt"'
run login-messages.sh; ok "again: no second backup" '[ $rc = 0 ] && [ "$(ls "$T"/root/etc/ssh/sshrc.*.bak | wc -l)" -eq 1 ]'

#@ quiet-messages
reset; printf 'session optional pam_motd.so motd=x\n# pam_motd.so\n' > "$T/root/etc/pam.d/sshd"; run quiet-messages.sh; run quiet-messages.sh; ok "quiet, twice" '[ $rc = 0 ] && [ "$(head -1 "$T/root/etc/pam.d/sshd")" = "#session optional pam_motd.so motd=x" ]'

#@ auto-updates
reset; run auto-updates.sh --reboot-at 03:30; ok "updates" '[ $rc = 0 ] && grep -q "Automatic-Reboot \"true\"" "$T/root/etc/apt/apt.conf.d/52auto-updates" && grep -q "{distro_id}:" "$T/root/etc/apt/apt.conf.d/52auto-updates" && grep -q "03:00" "$T/root/etc/systemd/system/apt-daily-upgrade.timer.d/override.conf"'

#@ auto-updates
reset; run auto-updates.sh; ok "no reboot by default" 'grep -q "Automatic-Reboot \"false\"" "$T/root/etc/apt/apt.conf.d/52auto-updates"'

#@ auto-updates
reset; run auto-updates.sh --reboot-at 25:00; ok "bad time" '[ $rc = 1 ]'

#@ auto-updates quiet-messages latest-git
for s in auto-updates quiet-messages latest-git; do reset; echo ID=debian > "$T/root/etc/os-release"; run $s.sh; ok "$s refuses Debian" '[ $rc = 1 ] && [ ! -s "$T/calls" ]'; done

#@ shell-profile
reset; printf 'mine1\n\n# <--Febkosq8 .bashrc - start-->\nold\n# <--Febkosq8 .bashrc - end-->\nmine2\n' > "$B"; run shell-profile.sh; cp "$B" "$T/b1"; run shell-profile.sh
ok "shell profile" '[ $rc = 0 ] && cmp -s "$B" "$T/b1" && grep -q mine1 "$B" && grep -q mine2 "$B" && ! grep -q "^old$" "$B" && [ "$(grep -c "^# <--Febkosq8 .bashrc - start-->$" "$B")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 .bashrc - end-->$" "$B")" = 1 ]'

#@ shell-profile
reset; printf '# <--Febkosq8 .bashrc - start-->\nkeep me\n' > "$B"; run shell-profile.sh; ok "broken block refused" '[ $rc = 1 ] && grep -q "keep me" "$B"'

#@ shell-profile
reset; run shell-profile.sh --default-zsh; ok "zsh" '[ $rc = 0 ] && grep -q "^# <--Febkosq8 .zshrc - end-->$" "$T/root/home/me/.zshrc" && grep -q "usermod -s" "$T/calls"'

#@ git
reset; run git.sh --name 'A B' --email a@b.c --github-ssh; run git.sh --name 'A B' --email a@b.c --github-ssh
ok "git both addresses, no repeats" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global --get-all url.git@github.com:.insteadOf | wc -l)" -eq 2 ]'

#@ git
reset; run git.sh --name x; ok "git needs email" '[ $rc = 1 ]'

#@ tailscale
reset; run tailscale.sh --routes 10.0.0.0/24,fd00::/64 --exit-node; ok "tailscale" '[ $rc = 0 ] && grep -q "advertise-routes=10.0.0.0/24,fd00::/64" "$T/calls" && [ -s "$T/root/etc/sysctl.d/99-tailscale.conf" ]'

#@ tailscale
reset; run tailscale.sh --routes 10.0.0.0; ok "tailscale bad range" '[ $rc = 1 ] && [ ! -s "$T/calls" ]'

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

#@ node
reset; nodefake; rm "$T/root/home/me/.nvm/nvm.sh"; fake bash 'case "$#:$1" in 1:*nvm.sh) echo "bash PROFILE=$PROFILE $*" >> '"$T"'/calls; mkdir -p "$NVM_DIR"; cp '"$T"'/nvmfake "$NVM_DIR/nvm.sh";; *) '"$BASH"' "$@";; esac'; echo 'nvm() { [ "$1" != which ] || echo '"$T"'/nodebin/node; }' > "$T/nvmfake"; run node.sh --node-version 24
ok "nvm installer leaves shell files alone" '[ $rc = 0 ] && grep -q "bash PROFILE=/dev/null" "$T/calls"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P
ok "container defaults" '[ $rc = 0 ] && grep -q "pct create 100 local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst .*--rootfs local-lvm:8 .*ip=dhcp .*--unprivileged 1 --features nesting=1 --onboot 1 --ssh-public-keys" "$T/calls" && grep -q "pveam download local ubuntu-24.04" "$T/calls" && grep -q "pct start 100" "$T/calls"'
ok "container steps in order" '[ "$(grep -Eo "setup/[a-z0-9/-]+\.sh" "$T/calls" | tr "\n" " ")" = "setup/base-system.sh setup/create-user.sh setup/harden-ssh.sh setup/firewall.sh setup/fail2ban.sh setup/login-messages.sh setup/ubuntu/auto-updates.sh setup/ubuntu/quiet-messages.sh setup/shell-profile.sh " ]'
ok "container step options" 'grep -q "base-system.sh --defaults --timezone Europe/London" "$T/calls" && grep -q "create-user.sh --defaults --user me --copy-keys-from root$" "$T/calls" && grep -q "harden-ssh.sh --defaults --port 22 --user me" "$T/calls" && grep -q "runuser -u me -- env HOME=/home/me" "$T/calls"'
ok "container sets language" '! grep "pct exec" "$T/calls" | grep -v "^pct exec 100 -- env -u LC_ALL -u LANGUAGE LANG=C.UTF-8 " | grep -q "^pct exec" '
ok "container temp sudo removed" 'grep -q "99-ubuntu-container-setup" "$T/calls" && grep -q "rm -f .*99-ubuntu-container-setup" "$T/calls" && grep -q "ssh -p 22 me@10.0.0.5" "$T/out"'

#@ ubuntu-container
reset; pve; touch "$T/flag.tpl"; run ubuntu-container.sh --defaults $P; ok "container template kept" '[ $rc = 0 ] && ! grep -q "pveam download" "$T/calls"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --ubuntu 24.10; ok "container --ubuntu 24.10 override" '[ $rc = 0 ] && grep -q "pct create 100 local:vztmpl/ubuntu-24.10-standard_24.10-1_amd64.tar.zst" "$T/calls"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P; h1=$(sed -n "s/.*pct create .*--hostname \([^ ]*\) .*/\1/p" "$T/calls"); : > "$T/calls"; run ubuntu-container.sh --defaults $P; h2=$(sed -n "s/.*pct create .*--hostname \([^ ]*\) .*/\1/p" "$T/calls"); ok "container random host name" '[ $rc = 0 ] && [ "$(printf "%s\n%s\n" "$h1" "$h2" | grep -Ecx "ubuntu-[a-z0-9]{4}")" = 2 ] && [ "$h1" != "$h2" ] && grep -q "Host name *$h2" "$T/out"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --docker --tailscale --pnpm --zsh --git-name 'A B' --git-email a@b.c --passwordless-sudo --skip firewall --skip fail2ban --cloudflared --latest-git
ok "container extras" '[ $rc = 0 ] && grep -q "nesting=1,keyctl=1" "$T/calls" && grep -q "pct set 100 --dev0 /dev/net/tun" "$T/calls" && grep -q "node.sh --defaults --pnpm$" "$T/calls" && grep -q "shell-profile.sh --defaults --default-zsh" "$T/calls" && grep -q "git.sh --defaults --name A B --email a@b.c" "$T/calls" && grep -q "passwordless-sudo" "$T/calls" && ! grep -Eq "firewall.sh|fail2ban.sh|99-ubuntu" "$T/calls" && grep -q tailscale.sh "$T/calls" && grep -q latest-git.sh "$T/calls" && grep -q cloudflared.sh "$T/calls"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --ip 192.168.1.50/24 --gateway 192.168.1.1 --vlan 20 --id 120 --privileged --docker --no-start-on-boot
ok "container fixed address" '[ $rc = 0 ] && grep -q "pct create 120 .*ip=192.168.1.50/24,gw=192.168.1.1,tag=20 .*--unprivileged 0 --features nesting=1 --onboot 0" "$T/calls"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults --user me --skip harden-ssh; ok "container without keys skips harden" '[ $rc = 0 ] && ! grep -q harden-ssh.sh "$T/calls" && ! grep -q ssh-public-keys "$T/calls"'

#@ ubuntu-container
for a in '--defaults' '--defaults --user me' '--id 101' '--id 5' '--ip 192.168.1.5/24' '--ip 1.2.3/24 --gateway 1.1.1.1'; do reset; pve; case $a in --defaults*) run ubuntu-container.sh $a;; *) run ubuntu-container.sh --defaults $P $a;; esac; ok "container refuses: $a" '[ $rc = 1 ] && ! grep -q "pct create" "$T/calls"'; done

#@ ubuntu-container
for a in '--bridge nope' '--skip base-system' '--ubuntu 18.04' '--storage local-zfs' '--disk 0' '--ssh-port 70000'; do reset; pve; run ubuntu-container.sh --defaults $P $a; ok "container refuses: $a" '[ $rc = 1 ] && ! grep -q "pct create" "$T/calls"'; done

#@ ubuntu-container
for a in '--git-name x' '--timezone Mars/Base' '--vlan 5000' '--hostname a_b' '--bad'; do reset; pve; run ubuntu-container.sh --defaults $P $a; ok "container refuses: $a" '[ $rc = 1 ] && ! grep -q "pct create" "$T/calls"'; done

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.firewall.sh"; run ubuntu-container.sh --defaults $P; ok "container failed step stops" '[ $rc = 1 ] && grep -q "pct destroy 100" "$T/out" && ! grep -q fail2ban.sh "$T/calls"'

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.shell-profile.sh"; run ubuntu-container.sh --defaults $P; ok "container temp sudo removed on failure" '[ $rc = 1 ] && grep -q "rm -f .*99-ubuntu-container-setup" "$T/calls"'

#@ ubuntu-container
reset; pve; touch "$T/flag.nonet"; run ubuntu-container.sh --defaults $P; ok "container no network" '[ $rc = 1 ] && grep -q "no working network" "$T/out" && ! grep -q base-system "$T/calls"'

#@ firewall
reset; run firewall.sh; L="$S/$(ls "$S" | grep -E "^firewall-$NAMEPAT$")"; ok "state: one file per run, header and exit code" '[ $rc = 0 ] && [ "$(logs "$S" firewall)" = 1 ] && [ "$(sed -n 1p "$L")" = "Firewall setup" ] && [ "$(sed -n 2p "$L")" = "firewall.sh 1.0.0" ] && [ "$(sed -n 3p "$L")" = "https://github.com/febkosq8/utils-scripts" ] && grep -q "^Args: $" "$L" && grep -q "^User: me$" "$L" && grep -Eq "^Start: [0-9]{2}[A-Z][a-z]{2}[0-9]{4}_[0-9]{2}-[0-9]{2}-[0-9]{2}$" "$L" && grep -q "^Exit code: 0$" "$L" && grep -Eq "^End: [0-9]{2}[A-Z][a-z]{2}[0-9]{4}_" "$L" && grep -q "^Run time: " "$L"'
ok "state: folder 0700, file 0600" '[ "$(mode "$S")" = 0700 ] && [ "$(mode "$L")" = 0600 ]'
ok "state: holds every line shown on screen" '(while IFS= read -r l; do grep -Fqx -- "$l" "$L" || exit 1; done < "$T/out")'
ok "start block comes first" '[ "$(head -6 "$T/out" | cut -d: -f1 | tr -s " " | tr "\n" ,)" = "Script ,Title ,Desc ,Version ,Repo ,State file ," ] && [ "$(sed -n 1p "$T/out")" = "Script     : firewall.sh" ] && [ "$(sed -n 2p "$T/out")" = "Title      : Firewall setup" ] && grep -q "^Desc       : Turns on UFW" "$T/out" && [ "$(sed -n 4p "$T/out")" = "Version    : 1.0.0" ] && [ "$(sed -n 6p "$T/out")" = "State file : $L" ] && grep -q "^State file : $L$" "$L"'
ok "lines have time and level" '! sed 1,6d "$T/out" | grep -Ev "$LINEPAT" | grep -q . && tail -1 "$T/out" | grep -Eq "\[SUCCESS\] \[firewall\] Finished in [0-9]+s\.$" && grep -q "\[INFO\] \[firewall\] State file: $L$" "$T/out"'
ok "DEBUG only in the state file without --verbose" '! grep -q "\[DEBUG\]" "$T/out" && grep -q "\[DEBUG\] \[firewall\]" "$L"'
run firewall.sh --verbose; ok "DEBUG shown with --verbose" '[ $rc = 0 ] && grep -q "\[DEBUG\] \[firewall\]" "$T/out" && [ "$(logs "$S" firewall)" = 2 ]'

#@ base-system
reset; fake apt-get 'echo "apt-get said $*"'; run base-system.sh --timezone Europe/London; L="$S/$(readlink "$S/base-system-latest.log")"; ok "state: command output copied" '[ $rc = 0 ] && grep -q "^apt-get said .* update$" "$T/out" && grep -q "^apt-get said .* update$" "$L" && grep -q "^apt-get said .* install -y " "$L"'

#@ firewall
reset; run firewall.sh --interface nope; L="$S/$(readlink "$S/firewall-latest.log")"; ok "state: failed run records the code" '[ $rc = 1 ] && [ "$(logs "$S" firewall)" = 1 ] && grep -q "^Exit code: 1$" "$L" && grep -Eq "\[ERROR\] \[firewall\] .*nope" "$L" && grep -Eq "\[ERROR\] \[firewall\] Failed after [0-9]+s, exit code 1\.$" "$L" && tail -1 "$T/out" | grep -Eq "\[ERROR\] \[firewall\] Failed after [0-9]+s, exit code 1\.$"'

#@ git
reset; run git.sh --name x; L="$S/$(readlink "$S/git-latest.log")"; ok "ERROR line on fail" '[ $rc = 1 ] && grep -Eq "^\[[0-9:]{8}\] \[ERROR\] \[git\] " "$T/out" && grep -q "^Exit code: 1$" "$L"'
env -u SUDO_USER PATH="$TESTPATH" HOME="$T/root/home/me" dash "$T/scripts/git.sh" --name x >"$T/so" 2>"$T/se" </dev/null; ok "ERROR on stderr, the rest on stdout" 'grep -q "\[ERROR\] \[git\] Give your email" "$T/se" && ! grep -q "\[ERROR\]" "$T/so" && grep -q "\[INFO\] \[git\] State file" "$T/so" && ! grep -q "\[INFO\]" "$T/se"'

#@ firewall
reset; mkdir -p "$S"; for i in 0 1 2 3 4 5 6 7 8 9; do : > "$S/firewall-0${i}Jan2020_00-00-00.log"; touch -t 20200101000$i "$S/firewall-0${i}Jan2020_00-00-00.log"; done; touch -t 202001020000 "$S/firewall-00Jan2020_00-00-00.log"; run firewall.sh
ok "state: 11th file leaves the 10 newest by time" '[ $rc = 0 ] && [ "$(logs "$S" firewall)" = 10 ] && [ ! -e "$S/firewall-01Jan2020_00-00-00.log" ] && [ -e "$S/firewall-00Jan2020_00-00-00.log" ] && [ -e "$S/firewall-09Jan2020_00-00-00.log" ]'
ok "state: latest points at the newest" '[ "$(readlink "$S/firewall-latest.log")" = "$(ls -t "$S" | grep -E "^firewall-$NAMEPAT$" | head -1)" ] && grep -q "^Exit code: 0$" "$S/firewall-latest.log"'

#@ firewall
reset; run firewall.sh; run firewall.sh; ok "state: two runs in a row, two files" '[ $rc = 0 ] && [ "$(logs "$S" firewall)" = 2 ]'

#@ git
reset; fake id 'case "$*" in -u) echo 1000;; -un) echo me;; *) :;; esac'; run git.sh --name 'A B' --email a@b.c; ok "state: user run goes to XDG_STATE_HOME" '[ $rc = 0 ] && [ "$(logs "$T/xdg/febkosq8-utils-scripts" git)" = 1 ] && [ ! -e "$S" ] && [ "$(mode "$T/xdg/febkosq8-utils-scripts")" = 0700 ]'

#@ base-system cloudflared create-user docker fail2ban firewall
for n in base-system cloudflared create-user docker fail2ban firewall; do reset; run $n.sh --help; ok "$n --help" '[ $rc = 0 ] && [ "$(sed -n 1p "$T/out")" = "Script     : $n.sh" ] && grep -q "^Version    : 1.0.0$" "$T/out" && grep -q "^Repo       : https://github.com/febkosq8/utils-scripts$" "$T/out" && grep -q "^Usage: $n.sh " "$T/out" && ! grep -q "State file" "$T/out" && [ ! -e "$S" ] && [ ! -e "$T/xdg" ] && [ ! -s "$T/calls" ]'; done

#@ git harden-ssh login-messages node remote-desktop shell-profile
for n in git harden-ssh login-messages node remote-desktop shell-profile; do reset; run $n.sh --help; ok "$n --help" '[ $rc = 0 ] && [ "$(sed -n 1p "$T/out")" = "Script     : $n.sh" ] && grep -q "^Version    : 1.0.0$" "$T/out" && grep -q "^Repo       : https://github.com/febkosq8/utils-scripts$" "$T/out" && grep -q "^Usage: $n.sh " "$T/out" && ! grep -q "State file" "$T/out" && [ ! -e "$S" ] && [ ! -e "$T/xdg" ] && [ ! -s "$T/calls" ]'; done

#@ tailscale vscode ubuntu-container auto-updates latest-git quiet-messages
for n in tailscale vscode ubuntu-container auto-updates latest-git quiet-messages; do reset; run $n.sh --help; ok "$n --help" '[ $rc = 0 ] && [ "$(sed -n 1p "$T/out")" = "Script     : $n.sh" ] && grep -q "^Version    : 1.0.0$" "$T/out" && grep -q "^Repo       : https://github.com/febkosq8/utils-scripts$" "$T/out" && grep -q "^Usage: $n.sh " "$T/out" && ! grep -q "State file" "$T/out" && [ ! -e "$S" ] && [ ! -e "$T/xdg" ] && [ ! -s "$T/calls" ]'; done

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --verbose; ok "container: steps timed, verbose passed on" '[ $rc = 0 ] && grep -Eq "\[SUCCESS\] \[ubuntu-container\] base-system finished in [0-9]+s\.$" "$T/out" && grep -Eq "\[SUCCESS\] \[ubuntu-container\] shell-profile finished in [0-9]+s\.$" "$T/out" && grep -q "base-system.sh --defaults --timezone Europe/London --verbose" "$T/calls" && grep -q "State files of the steps" "$T/out" && tail -1 "$T/out" | grep -Eq "Finished in [0-9]+s\.$" && [ "$(logs "$S" ubuntu-container)" = 1 ]'

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.firewall.sh"; run ubuntu-container.sh --defaults $P; ok "container: failed step names its state file" '[ $rc = 1 ] && grep -Eq "\[ERROR\] \[ubuntu-container\] firewall failed after [0-9]+s\. Its state file in the container: .*febkosq8-utils-scripts/firewall-latest\.log" "$T/out" && grep -q "^Exit code: 1$" "$S/ubuntu-container-latest.log"'

#@ firewall
reset; run firewall.sh --state-dir "$T/mystate"; ok "--state-dir puts the file there" '[ $rc = 0 ] && grep -Eq "^State file : $T/mystate/firewall-$NAMEPAT$" "$T/out" && [ -f "$(sed -n "s/^State file : //p" "$T/out")" ] && [ "$(logs "$T/mystate" firewall)" = 1 ] && [ -L "$T/mystate/firewall-latest.log" ] && [ ! -e "$S" ] && [ "$(mode "$T/mystate")" = 0700 ] && grep -q "State file: $T/mystate/firewall-" "$T/out"'

#@ firewall
reset; : > "$T/notadir"; run firewall.sh --state-dir "$T/notadir/x"; ok "--state-dir that cannot be written fails" '[ $rc = 1 ] && grep -Eq "\[ERROR\] \[firewall\] Cannot write state files to " "$T/out" && ! grep -q "ufw " "$T/calls"'

#@ firewall
reset; run firewall.sh --state-dir; ok "--state-dir needs a value" '[ $rc = 1 ] && grep -q "state-dir needs a folder" "$T/out"'

#@ firewall
reset; run firewall.sh --state-dir --verbose; ok "--state-dir refuses an option as value" '[ $rc = 1 ] && grep -q "state-dir needs a folder" "$T/out"'


#@ firewall
for m in 0755 1777 0750; do reset; rm -rf "$T/d"; mkdir "$T/d"; chmod $m "$T/d"; run firewall.sh --state-dir "$T/d"
ok "C existing folder keeps $m, file 0600" '[ $rc = 0 ] && [ "$(mode "$T/d")" = $m ] && [ "$(mode "$T"/d/firewall-[0-9]*)" = 0600 ]'; done

#@ firewall
reset; mkdir -p "$S"; chmod 755 "$S"; run firewall.sh; ok "C existing default folder keeps 0755" '[ $rc = 0 ] && [ "$(mode "$S")" = 0755 ]'

#@ firewall
reset; rm -rf "$T/n"; run firewall.sh --state-dir "$T/n/a/b"; ok "C new folders are 0700" '[ $rc = 0 ] && [ "$(mode "$T/n")$(mode "$T/n/a")$(mode "$T/n/a/b")" = 070007000700 ]'

#@ git
reset; rm -rf "$T/d"; mkdir "$T/d"; rm "$T/bin/sleep"
for i in 1 2 3; do env -u SUDO_USER PATH="$TESTPATH" HOME="$T/root/home/me" dash "$T/scripts/git.sh" --name A --email a@b.c --state-dir "$T/d" >"$T/o$i" 2>&1 </dev/null & done; wait; cat "$T"/o[123] > "$T/out"
ok "E three at once: 3 files, 1 footer each, all 0600" '[ "$(logs "$T/d" git)" = 3 ] && [ "$(grep -c "^Exit code: " "$T"/d/git-[0-9]*.log | grep -c ":1$")" = 3 ] && [ "$(for f in "$T"/d/git-[0-9]*.log; do mode "$f"; done | sort -u)" = 0600 ]'

#@ git
k=link; reset; rm "$T/bin/sleep"; rm -rf "$T/d" "$T/missing"; mkdir "$T/d"; echo keep > "$T/victim"; block mk_$k; before=$(ls "$T/d"); run $G --state-dir "$T/d"; new=$(readlink "$T/d/git-latest.log")
ok "E name taken by $k: untouched, next second used" '[ $rc = 0 ] && [ "$(cat "$T/victim")" = keep ] && [ ! -e "$T/missing" ] && [ -f "$T/d/$new" ] && [ ! -L "$T/d/$new" ] && ! echo "$before" | grep -Fqx "$new"'

#@ git
k=dang; reset; rm "$T/bin/sleep"; rm -rf "$T/d" "$T/missing"; mkdir "$T/d"; echo keep > "$T/victim"; block mk_$k; before=$(ls "$T/d"); run $G --state-dir "$T/d"; new=$(readlink "$T/d/git-latest.log")
ok "E name taken by $k: untouched, next second used" '[ $rc = 0 ] && [ "$(cat "$T/victim")" = keep ] && [ ! -e "$T/missing" ] && [ -f "$T/d/$new" ] && [ ! -L "$T/d/$new" ] && ! echo "$before" | grep -Fqx "$new"'

#@ git
k=fifo; reset; rm "$T/bin/sleep"; rm -rf "$T/d" "$T/missing"; mkdir "$T/d"; echo keep > "$T/victim"; block mk_$k; before=$(ls "$T/d"); run $G --state-dir "$T/d"; new=$(readlink "$T/d/git-latest.log")
ok "E name taken by $k: untouched, next second used" '[ $rc = 0 ] && [ "$(cat "$T/victim")" = keep ] && [ ! -e "$T/missing" ] && [ -f "$T/d/$new" ] && [ ! -L "$T/d/$new" ] && ! echo "$before" | grep -Fqx "$new"'

#@ git
k=file; reset; rm "$T/bin/sleep"; rm -rf "$T/d" "$T/missing"; mkdir "$T/d"; echo keep > "$T/victim"; block mk_$k; before=$(ls "$T/d"); run $G --state-dir "$T/d"; new=$(readlink "$T/d/git-latest.log")
ok "E name taken by $k: untouched, next second used" '[ $rc = 0 ] && [ "$(cat "$T/victim")" = keep ] && [ ! -e "$T/missing" ] && [ -f "$T/d/$new" ] && [ ! -L "$T/d/$new" ] && ! echo "$before" | grep -Fqx "$new" && [ "$(cat "$T/d"/git-[0-9]*.log | grep -c "^keep$")" = 6 ]'

#@ git
k=null; reset; rm "$T/bin/sleep"; rm -rf "$T/d" "$T/missing"; mkdir "$T/d"; echo keep > "$T/victim"; block mk_$k; before=$(ls "$T/d"); run $G --state-dir "$T/d"; new=$(readlink "$T/d/git-latest.log")
ok "E name taken by $k: untouched, next second used" '[ $rc = 0 ] && [ "$(cat "$T/victim")" = keep ] && [ ! -e "$T/missing" ] && [ -f "$T/d/$new" ] && [ ! -L "$T/d/$new" ] && ! echo "$before" | grep -Fqx "$new"'

#@ git
k=dir; reset; rm "$T/bin/sleep"; rm -rf "$T/d" "$T/missing"; mkdir "$T/d"; echo keep > "$T/victim"; block mk_$k; before=$(ls "$T/d"); run $G --state-dir "$T/d"; new=$(readlink "$T/d/git-latest.log")
ok "E name taken by $k: untouched, next second used" '[ $rc = 0 ] && [ "$(cat "$T/victim")" = keep ] && [ ! -e "$T/missing" ] && [ -f "$T/d/$new" ] && [ ! -L "$T/d/$new" ] && ! echo "$before" | grep -Fqx "$new"'

#@ git
reset; rm -rf "$T/d" "$T/other"; mkdir "$T/d" "$T/other"; ln -s "$T/other" "$T/d/git-latest.log"; run $G --state-dir "$T/d"; ok "latest link to a folder is replaced, not followed" '[ $rc = 0 ] && [ -z "$(ls "$T/other")" ] && [ -f "$T/d/$(readlink "$T/d/git-latest.log")" ]'

#@ git
reset; rm -rf "$T/w"; mkdir "$T/w"; (cd "$T/w" && run $G --state-dir rel/logs; exit $rc); rc=$?; ok "relative folder, shown as a full path" '[ $rc = 0 ] && [ "$(logs "$T/w/rel/logs" git)" = 1 ] && grep -q "^State file : $T/w/rel/logs/git-" "$T/out" && grep -q "^Exit code: 0$" "$T/w/rel/logs/git-latest.log"'

#@ git
reset; run $G --state-dir "$T/a b/c d"; ok "folder with spaces" '[ $rc = 0 ] && [ "$(logs "$T/a b/c d" git)" = 1 ] && grep -q "^Exit code: 0$" "$T/a b/c d/git-latest.log"'

#@ git
reset; rm -rf "$T/d"; mkdir "$T/d"; chmod 555 "$T/d"; run $G --state-dir "$T/d"; ok "folder without write access fails, mode kept" '[ $rc = 1 ] && grep -q "Cannot write state files to $T/d\." "$T/out" && [ "$(mode "$T/d")" = 0555 ]'

#@ git
reset; run $G --state-dir /usr/lib; ok "folder owned by root, not writable, fails" '[ $rc = 1 ] && grep -q "Cannot write state files to /usr/lib\." "$T/out"'

#@ git
reset; mkdir -p "$T/a b"; ln -sfn "$T/a b" "$T/dl"; run $G --state-dir "$T/dl"; ok "folder given as a link" '[ $rc = 0 ] && [ "$(logs "$T/a b" git)" = 1 ]'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P $O --state-dir "$T/c s"
ok "D root steps get --state-dir, user steps do not" '[ $rc = 0 ] && [ "$(grep -c "setup/.*--state-dir $T/c s" "$T/calls")" = 9 ] && [ "$(grep -Ec "setup/(shell-profile|git|node)\.sh" "$T/calls")" = 3 ] && ! grep -E "setup/(shell-profile|git|node)\.sh" "$T/calls" | grep -q state-dir'
ok "D end line names both folders" 'grep -q "inside the container: $T/c s and /home/me/.local/state/febkosq8-utils-scripts$" "$T/out"'
ok "D user steps ignore the host XDG_STATE_HOME" '[ "$(grep -c "XDG_STATE_HOME=/home/me/.local/state " "$T/calls")" = 3 ]'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --skip shell-profile --state-dir "$T/cs"; ok "D no user step: only the root folder named" '[ $rc = 0 ] && grep -q "inside the container: $T/cs$" "$T/out"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P; ok "D default: both default folders" '[ $rc = 0 ] && grep -q "inside the container: .*/var/log/febkosq8-utils-scripts and /home/me/.local/state/febkosq8-utils-scripts$" "$T/out"'

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.shell-profile.sh"; run ubuntu-container.sh --defaults $P --state-dir "$T/cs"; ok "D failed user step names the user folder" '[ $rc = 1 ] && grep -q "Its state file in the container: /home/me/.local/state/febkosq8-utils-scripts/shell-profile-latest.log\." "$T/out"'

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.firewall.sh"; run ubuntu-container.sh --defaults $P --state-dir "$T/cs"; ok "D failed root step names the given folder" '[ $rc = 1 ] && grep -q "Its state file in the container: $T/cs/firewall-latest.log\." "$T/out"'

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.firewall.sh"; sedi '2s#^#case " $* " in *" test -e "*) exit 1;; esac; #' "$T/bin/pct"; run ubuntu-container.sh --defaults $P --state-dir "$T/cs"; ok "D no file written: none named" '[ $rc = 1 ] && grep -q "It left no state file in the container\." "$T/out" && ! grep -q "firewall-latest" "$T/out"'

#@ base-system
reset; rm -f "$T/bin"/*; : > "$T/out"
for c in apt apt-get dnf pacman ufw systemctl sudo sshd useradd usermod passwd docker curl install; do ! PATH="$TESTPATH" type -P "$c" >> "$T/out"; done
ok "no real system command can be reached" '[ ! -s "$T/out" ]'

#@ firewall
reset; run firewall.sh
ok "firewall blocks incoming, before it turns on" '[ $rc = 0 ] && [ "$(at "ufw default deny incoming")" -lt "$(at "ufw --force enable")" ] && [ "$(at "ufw default allow outgoing")" -lt "$(at "ufw --force enable")" ] && [ "$(grep -c "^ufw default " "$T/calls")" = 2 ]'
ok "firewall opens SSH for TCP only, starts at boot" 'grep -qx "ufw allow in on eth0 to any port 22 proto tcp comment SSH over eth0 on port 22" "$T/calls" && grep -qx "systemctl enable --quiet ufw.service" "$T/calls"'

#@ harden-ssh
reset; run harden-ssh.sh --port 2222 --user me; "$T/bin/sshd" -T | tr '[:upper:]' '[:lower:]' > "$T/eff"
for l in 'permitrootlogin no' 'permitemptypasswords no' 'pubkeyauthentication yes' 'passwordauthentication no' 'kbdinteractiveauthentication no' 'x11forwarding no' 'maxauthtries 3' 'allowusers me'; do ok "harden sets: $l" 'grep -qx "$l" "$T/eff"'; done

#@ harden-ssh
for l in 'PermitRootLogin yes' 'PasswordAuthentication yes' 'KbdInteractiveAuthentication yes'; do
    reset; echo "$l" > "$T/new"; cat "$T/root/etc/ssh/sshd_config" >> "$T/new"; cp "$T/new" "$T/root/etc/ssh/sshd_config"; run harden-ssh.sh --port 2222 --user me
    ok "harden refuses an earlier line: $l" '[ $rc = 1 ] && [ ! -f "$C" ] && grep -q "Another SSH setting overrides" "$T/out" && ! grep -q restart "$T/calls"'; done

#@ fail2ban
reset; run fail2ban.sh
for l in 'enabled = true' 'port = 22' 'backend = systemd' 'ignoreip = 127.0.0.1/8 ::1 100.64.0.0/10' 'bantime = 1h' 'findtime = 10m' 'maxretry = 3' 'banaction = nftables-multiport'; do ok "fail2ban sets: $l" 'grep -qxF "$l" "$F"'; done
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
reset; typed harden-ssh.sh '2222|me ubuntu'; ok "ask: harden" '[ $rc = 0 ] && grep -q "^AllowUsers me ubuntu$" "$C" && grep -q "^Port 2222" "$C"'

#@ harden-ssh
reset; typed harden-ssh.sh 'me' --port 2222; ok "ask: harden, only the missing one" '[ $rc = 0 ] && grep -q "^AllowUsers me$" "$C" && ! grep -q "SSH port to use" "$T/out"'

#@ harden-ssh
reset; typed harden-ssh.sh '|'; ok "ask: harden, empty refused" '[ $rc = 1 ] && [ ! -f "$C" ]'

#@ harden-ssh
reset; typed harden-ssh.sh '' --defaults; ok "defaults: harden asks nothing and stops" '[ $rc = 1 ] && ! grep -q "to use" "$T/out"'

#@ create-user
reset; mkdir -p "$T/root/home/new"; typed create-user.sh 'new|ubuntu|n|y'; ok "ask: create user" '[ $rc = 0 ] && [ -s "$K" ] && grep -q NOPASSWD "$T/root/etc/sudoers.d/90-new" && ! grep -q runuser "$T/calls"'

#@ create-user
reset; mkdir -p "$T/root/home/new"; typed create-user.sh '||' --user new; ok "ask: create user, no is the default" '[ $rc = 0 ] && ! grep -q NOPASSWD "$T/root/etc/sudoers.d/90-new"'

#@ firewall
reset; typed firewall.sh ''; ok "ask: firewall, Enter takes the default" '[ $rc = 0 ] && grep -q "allow in on eth0 " "$T/calls"'

#@ firewall
reset; touch "$T/flag.ts"; typed firewall.sh 'tailscale0|y'; ok "ask: firewall, typed" '[ $rc = 0 ] && ! grep -q "allow in on eth0 to" "$T/calls" && grep -q "route allow" "$T/calls"'

#@ fail2ban
reset; typed fail2ban.sh '192.168.1.0/24 10.0.0.1'; ok "ask: fail2ban" '[ $rc = 0 ] && grep -q "192.168.1.0/24 10.0.0.1$" "$F"'

#@ fail2ban
reset; typed fail2ban.sh 'hello'; ok "ask: fail2ban, bad address" '[ $rc = 1 ] && [ ! -f "$F" ]'

#@ base-system
reset; typed base-system.sh 'Europe/London'; ok "ask: base" '[ $rc = 0 ] && grep -q "set-timezone Europe/London" "$T/calls"'

#@ tailscale
reset; typed tailscale.sh '10.0.0.0/24|y|y'; ok "ask: tailscale" '[ $rc = 0 ] && grep -q "advertise-routes=10.0.0.0/24" "$T/calls" && grep -q "exit-node=true" "$T/calls" && grep -q "accept-routes=true" "$T/calls"'

#@ tailscale
# A slow copy to the state file must not let a question overtake what was printed before it.
reset; slowtee 0.3; typed tailscale.sh '10.0.0.0/24|y|y'; ok "ask: tailscale, slow copy" '[ $rc = 0 ] && grep -q "accept-routes=true" "$T/calls"'

#@ tailscale
reset; typed tailscale.sh '' --defaults; ok "defaults: tailscale" '[ $rc = 0 ] && ! grep -Eq "advertise|accept-routes" "$T/calls"'

#@ auto-updates
reset; typed auto-updates.sh '03:30'; ok "ask: updates" '[ $rc = 0 ] && grep -q "Automatic-Reboot \"true\"" "$T/root/etc/apt/apt.conf.d/52auto-updates"'

#@ shell-profile
reset; typed shell-profile.sh 'y|y'; ok "ask: shell" '[ $rc = 0 ] && [ -s "$T/root/home/me/.zshrc" ] && grep -q "usermod -s" "$T/calls"'

#@ shell-profile
reset; typed shell-profile.sh 'n'; ok "ask: shell, no zsh" '[ $rc = 0 ] && [ ! -e "$T/root/home/me/.zshrc" ]'

#@ git
reset; typed git.sh 'A B|a@b.c||y'; ok "ask: git" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global user.name)" = "A B" ]'
typed git.sh '|||'; ok "ask: git, old name kept" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global user.name)" = "A B" ]'

#@ docker
reset; typed docker.sh 'me'; ok "ask: docker" '[ $rc = 0 ] && grep -q "aG docker me" "$T/calls"'

#@ remote-desktop
reset; fake xfce4-session :; fake ufw 'echo "ufw $*" >> "$TD/calls"; [ "$1" != status ] || echo "Default: deny (incoming), allow (outgoing)"'; typed remote-desktop.sh 'me|xfce|eth0'; ok "ask: remote desktop" '[ $rc = 0 ] && grep -q "allow in on eth0 to any port 3389" "$T/calls"'

#@ ubuntu-container
reset; pve; typed ubuntu-container.sh "|web||||||||||192.168.1.9/24|192.168.1.1|||me|$T/hostkey.pub||||firewall|2222||y|||||Alex|a@b.c|"; ok "ask: container" '[ $rc = 0 ] && grep -q "pct create 100 .*--hostname web .*ip=192.168.1.9/24,gw=192.168.1.1" "$T/calls" && grep -q "harden-ssh.sh --defaults --port 2222" "$T/calls" && grep -q docker.sh "$T/calls" && ! grep -q firewall.sh "$T/calls" && grep -q "git.sh --defaults --name Alex" "$T/calls" && grep -q "passwd me" "$T/calls"'

#@ ubuntu-container
reset; pve; typed ubuntu-container.sh "" --defaults $P; ok "defaults: container asks nothing" '[ $rc = 0 ] && ! grep -q "Container ID \[" "$T/out"'

#@ ubuntu-container
# The slow copy checks that the summary is on the screen before the question about it. The delay
# is long because the script checks a lot before the summary, and the copy must still be late by then.
reset; pve; slowtee 3; typed ubuntu-container.sh "n" $P --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --add-keys --passwordless-sudo --timezone Europe/London --skip shell-profile --ssh-port 22 --tailscale --docker --node --pnpm --pm2 --cloudflared --latest-git --git-name a --git-email a@b.c; ok "ask: container, only the confirm" '[ $rc = 1 ] && sed "/Create the container/q" "$T/out" | grep -q "^  Extras " && grep -q "Nothing was created" "$T/out" && ! grep -q "pct create" "$T/calls" && [ "$(grep -c "): $" "$T/out")" -le 1 ]'
