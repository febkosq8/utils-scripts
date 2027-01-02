#!/bin/bash
# Test cases: auto-updates.sh, base-system.sh and create-user.sh keep what is set on the machine now, also when it was set by hand.
# Run them with tests/run.sh --file base-now. See the top of base.sh.

apt_folder="$test_folder/root/etc/apt/apt.conf.d"
apt_settings="$apt_folder/52auto-updates"
package_folder="$test_folder/root/usr/share/unattended-upgrades"
systemd_folder="$test_folder/root/etc/systemd/system"
sudo_folder="$test_folder/root/etc/sudoers.d"

# Apt shows the settings in the files, one per line, as apt-config does. The files of these cases have only such lines, and comments.
fake_apt_config() {
    fake apt-config 'cat "$TEST_FOLDER"/root/etc/apt/apt.conf.d/* 2>/dev/null | grep -v "^//"'
}

# The settings file of the package, which has only the security updates, and the copy that the package keeps.
write_package_settings() {
    mkdir -p "$package_folder"
    echo 'Unattended-Upgrade::Allowed-Origins:: "${distro_id}:${distro_codename}-security";' > "$package_folder/50unattended-upgrades"
    cp "$package_folder/50unattended-upgrades" "$apt_folder/50unattended-upgrades"
}

# Usage: fake_timer TIMER TIME DELAY. systemd says that a file in /etc sets this time.
fake_timer() {
    fake systemctl '
        echo "systemctl $*" >> "$TEST_FOLDER/calls"
        [ "$1 $2" = "show '"$1"'" ] || exit 0
        echo "FragmentPath=/usr/lib/systemd/system/$2"
        echo "DropInPaths=$TEST_FOLDER/root/etc/systemd/system/$2.d/override.conf"
        echo "TimersCalendar={ OnCalendar='"$2"' ; next_elapse=Mon 2026-12-28 04:30:00 UTC }"
        echo "RandomizedDelayUSec='"$3"'"'
}

#@ auto-updates
reset_system
fake_apt_config
write_package_settings
test_case "updates now: the untouched file of the package does not count"
run_script new-system auto-updates.sh --defaults
check new-system "exit code 0" has_exit_code 0
check new-system "the normal updates are added" file_has "$apt_settings" "^Unattended-Upgrade::Allowed-Origins .*-updates"
check new-system "it restarts 20 minutes after the update" file_has "$apt_settings" 'Automatic-Reboot-Time "+20"'
check new-system "unused packages are removed" file_has "$apt_settings" 'Remove-Unused-Dependencies "true"'

test_case "updates now: never restart stays with --defaults"
run_script never auto-updates.sh --auto-updates-no-reboot
run_script still-never auto-updates.sh --defaults
check still-never "exit code 0" has_exit_code 0
check still-never "automatic restart is still off" file_has "$apt_settings" 'Automatic-Reboot "false"'
run_script with-option auto-updates.sh --defaults --auto-updates-reboot-after 30
check with-option "an option wins" file_has "$apt_settings" 'Automatic-Reboot-Time "+30"'

#@ auto-updates
reset_system
fake_apt_config
write_package_settings
cat >> "$apt_folder/50unattended-upgrades" <<'EOF'
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "03:45";
Unattended-Upgrade::Remove-Unused-Dependencies "false";
EOF
fake_timer apt-daily-upgrade.timer '*-*-* 04:30:00' 0
own_timer="$systemd_folder/apt-daily-upgrade.timer.d/override.conf"
mkdir -p "${own_timer%/*}"
echo "# mine" > "$own_timer"
test_case "updates now: apt settings made by hand stay with --defaults"
run_script by-hand auto-updates.sh --defaults
check by-hand "exit code 0" has_exit_code 0
check by-hand "the restart time stays" file_has "$apt_settings" 'Automatic-Reboot-Time "03:45"'
check by-hand "the no for unused packages stays" file_has "$apt_settings" 'Remove-Unused-Dependencies "false"'
check by-hand "unused kernels are removed, as nothing says no" file_has "$apt_settings" 'Remove-Unused-Kernel-Packages "true"'
check by-hand "only security updates" not file_has "$apt_settings" "codename}-updates"
check by-hand "the update time stays" file_has "$own_timer" "^OnCalendar=\*-\*-\* 04:30$"
check by-hand "the delay of the timer stays" file_has "$own_timer" "^RandomizedDelaySec=0$"
check by-hand "the other timer has the usual time" file_has "$systemd_folder/apt-daily.timer.d/override.conf" " 02:00$"
check by-hand "the old timer file has a copy" equals "# mine" "$(cat "$own_timer".*.bak)"
check by-hand "the last line names the time" shows "Updates install every day at '04:30'\. The system restarts at '03:45'"

test_case "updates now: apt settings made by hand are the defaults of the questions"
TERM=dumb answer_script only-enter auto-updates.sh '|||'
check only-enter "exit code 0" has_exit_code 0
check only-enter "the restart time stays" file_has "$apt_settings" 'Automatic-Reboot-Time "03:45"'
check only-enter "still only security updates" not file_has "$apt_settings" "codename}-updates"
TERM=dumb answer_script all-updates auto-updates.sh 'y|n'
check all-updates "a yes adds the normal updates" file_has "$apt_settings" "^Unattended-Upgrade::Allowed-Origins .*-updates"

# Apt takes on for a yes, and without a time it restarts at once.
reset_system
fake_apt_config
echo 'Unattended-Upgrade::Automatic-Reboot "on";' > "$apt_folder/99mine"
test_case "updates now: a restart time that the script cannot set stays"
run_script at-once auto-updates.sh --defaults
check at-once "exit code 0" has_exit_code 0
check at-once "it still restarts at once" file_has "$apt_settings" 'Automatic-Reboot-Time "now"'
check at-once "one line says so" shows_times 1 "The restart time 'now' is none that this script sets itself. It stays"

#@ auto-updates
# rpm says that the file is of a package, and with flag.changed that its text is not the one of the package.
use_system fedora dnf
dnf_settings="$test_folder/root/etc/dnf/automatic.conf"
mkdir "$test_folder/root/etc/dnf"
fake rpm '[ "$1" != -Vf ] || [ ! -f "$TEST_FOLDER/flag.changed" ] || echo "S.5....T.  c $2"'
cat > "$dnf_settings" <<'EOF'
[commands]
upgrade_type = security
reboot = never
reboot_command = "shutdown -r +5 'Restart'"

[emitters]
emit_via = email

[email]
email_to = me@example.com
EOF
cp "$dnf_settings" "$test_folder/dnf-before"
test_case "updates now: dnf settings of the package do not count, and those made by hand stay"
run_script package auto-updates.sh --defaults
check package "the package's file: all updates" file_has "$dnf_settings" "^upgrade_type = default$"
check package "the package's file: it restarts after 20 minutes" file_has "$dnf_settings" "^reboot_command = shutdown -r +20$"
check package "the package's file: no mail" not file_has "$dnf_settings" "email"

cp "$test_folder/dnf-before" "$dnf_settings"
touch "$test_folder/flag.changed"
run_script by-hand auto-updates.sh --defaults
check by-hand "by hand: exit code 0" has_exit_code 0
check by-hand "by hand: only security updates" file_has "$dnf_settings" "^upgrade_type = security$"
check by-hand "by hand: it never restarts" not file_has "$dnf_settings" "^reboot"
check by-hand "by hand: the mail settings stay" \
    equals "$(sed -n '/emitters/,$p' "$test_folder/dnf-before")" "$(sed -n '/emitters/,$p' "$dnf_settings")"
run_script again auto-updates.sh --defaults
check again "a rerun: it still never restarts" not file_has "$dnf_settings" "^reboot"
check again "a rerun: the mail settings stay" file_has "$dnf_settings" "^email_to = me@example.com$"

printf '[commands]\nreboot = when-needed\nreboot_command = systemctl reboot\n' > "$dnf_settings"
run_script own-command auto-updates.sh --defaults
check own-command "a restart command of your own stays" file_has "$dnf_settings" "^reboot_command = systemctl reboot$"

#@ base-system
reset_system
time_folder="$test_folder/root/var/lib/systemd/timesync"
fake systemctl '
    echo "systemctl $*" >> "$TEST_FOLDER/calls"
    case "$*" in
        "is-enabled systemd-timesyncd.service") cat "$TEST_FOLDER/flag.time-boot" ;;
        "is-active openntpd.service") cat "$TEST_FOLDER/flag.time-program" 2>/dev/null ;;
    esac'
echo disabled > "$test_folder/flag.time-boot"
test_case "time sync that was never on is turned on"
run_script never-on base-system.sh --defaults
check never-on "exit code 0" has_exit_code 0
check never-on "it is turned on" called "timedatectl set-ntp true"
# As the real one, it finds a time program that was just installed only after its service was stopped.
cp "$test_folder/bin/timedatectl" "$test_folder/timedatectl-before"
fake timedatectl '
    echo "timedatectl $*" >> "$TEST_FOLDER/calls"
    case $1 in
        set-ntp) grep -qx "systemctl stop systemd-timedated" "$TEST_FOLDER/calls" ;;
        list-timezones) echo Europe/London ;;
    esac'
run_script just-installed base-system.sh --defaults --timezone Europe/London
check just-installed "no time program before: one is installed, and the exit code is 0" has_exit_code 0
check just-installed "it is turned on" shows "SUCCESS.*Time sync turned on"
check just-installed "the time zone is set too" called "timedatectl set-timezone Europe/London"
mv "$test_folder/timedatectl-before" "$test_folder/bin/timedatectl"

test_case "time sync that was turned off stays off without a yes"
mkdir -p "$time_folder"
touch "$time_folder/clock"
run_script turned-off base-system.sh --defaults
check turned-off "exit code 0" has_exit_code 0
check turned-off "it has run before: it stays off" not called_like "set-ntp"
check turned-off "one line says so" shows_times 1 "Time sync was turned off on this machine\. It stays off"
echo masked > "$test_folder/flag.time-boot"
answer_script masked base-system.sh '|'
check masked "masked, only Enter: it stays off" not called_like "set-ntp"
answer_script yes base-system.sh '|y'
check yes "masked, a yes: it is turned on" called_before "systemctl unmask systemd-timesyncd.service" "timedatectl set-ntp true"

test_case "ask: base system, going back changes an answer"
answer_script back base-system.sh '|$|Europe/London|'
check back "exit code 0" has_exit_code 0
check back "the new time zone counts" called_like "set-timezone Europe/London"

test_case "another time program is left alone"
echo active > "$test_folder/flag.time-program"
run_script other-program base-system.sh --defaults
check other-program "exit code 0" has_exit_code 0
check other-program "time sync is not turned on" not called_like "set-ntp"
check other-program "one line names it" shows_times 1 "'openntpd' keeps the time of this machine"
fake systemd-detect-virt ':'
run_script in-container base-system.sh --defaults
check in-container "in a container, an info line says that the host does it" shows "INFO.*its host keeps the time"

#@ create-user
# In this fake system only me and ubuntu are login users, and with flag.one-user only me.
reset_system
fake getent '
    case $* in
        passwd)
            echo "root:x:0:0::$TEST_FOLDER/root/home/root:/bin/sh"
            echo "me:x:1000:1000::$TEST_FOLDER/root/home/me:/bin/sh"
            [ -f "$TEST_FOLDER/flag.one-user" ] || echo "ubuntu:x:1001:1001::$TEST_FOLDER/root/home/ubuntu:/bin/sh" ;;
        "passwd "*) echo "$2:x:1000:1000::$TEST_FOLDER/root/home/$2:/bin/sh" ;;
        *) echo "$2:x:27:" ;;
    esac'
test_case "create user: the default user"
run_script nobody create-user.sh --defaults
check nobody "two login users and no sudo: exit code 1" has_exit_code 1
check nobody "two login users and no sudo: an error that names the option" shows "ERROR.*--user <userName>"
SUDO_USER=ubuntu run_script caller create-user.sh --defaults
check caller "called with sudo: exit code 0" has_exit_code 0
check caller "called with sudo: the caller" shows "User to update: 'ubuntu'"
touch "$test_folder/flag.one-user"
run_script only-user create-user.sh --defaults
check only-user "one login user: that one" shows "User to update: 'me'"

#@ create-user
# me may run one command as root. The answers are for: keys, full sudo, and sudo without a password.
reset_system
own_rule="$sudo_folder/90-me"
fake sudo 'echo "    (root) NOPASSWD: /usr/bin/apt"'
fake useradd ':'
test_case "create user: full sudo for a user who lacks it takes a yes"
run_script defaults create-user.sh --user me --defaults
check defaults "--defaults: exit code 0" has_exit_code 0
check defaults "--defaults: no sudo rule" not test -e "$own_rule"
check defaults "--defaults: one line says that it stays" shows_times 1 "What 'me' can do with sudo stays as it is"
answer_script only-enter create-user.sh '||' --user me
check only-enter "only Enter: exit code 0" has_exit_code 0
check only-enter "only Enter: no sudo rule" not test -e "$own_rule"
answer_script yes create-user.sh '|y|' --user me
check yes "a yes: full sudo, with a password" file_has "$own_rule" "^me ALL=(ALL:ALL) ALL$"
rm -f "$own_rule"
answer_script back create-user.sh '|y|$|n' --user me
check back "going back from the next question, then a no: exit code 0" has_exit_code 0
check back "going back from the next question, then a no: no sudo rule" not test -e "$own_rule"
run_script option create-user.sh --user me --defaults --passwordless-sudo
check option "the option: full sudo" file_has "$own_rule" "NOPASSWD: ALL"
rm -f "$own_rule"
FEBKOSQ8_STEP=1 run_script new-container create-user.sh --user me --defaults
check new-container "a new container: full sudo as before" file_has "$own_rule" "^me ALL=(ALL:ALL) ALL$"
run_script new-user create-user.sh --user nobody2 --defaults
check new-user "a new user: full sudo as before" file_has "$sudo_folder/90-nobody2" "^nobody2 ALL=(ALL:ALL) ALL$"

test_case "create user: a rule with a limit is not full sudo"
run_function limited create-user.sh '
    sudo() { echo "    (ALL : ALL) $sudo_rule"; }
    for sudo_rule in "ALL, !/usr/bin/su" "NOEXEC: ALL" "NOEXEC: /usr/bin/vim, ALL" "NOTAFTER=20270101000000Z NOPASSWD: ALL" \
        "NOTBEFORE=20270101000000Z ALL" "CWD=/srv ALL" "CWD=* NOPASSWD: ALL" "NOEXEC: /usr/bin/vim, EXEC: ALL" "ALL"; do
        if sudo_is_full me; then echo "$sudo_rule: full"; else echo "$sudo_rule: limited"; fi
    done'
check limited "only the rules without a limit are full" equals "ALL, !/usr/bin/su: limited
NOEXEC: ALL: limited
NOEXEC: /usr/bin/vim, ALL: limited
NOTAFTER=20270101000000Z NOPASSWD: ALL: limited
NOTBEFORE=20270101000000Z ALL: limited
CWD=/srv ALL: limited
CWD=* NOPASSWD: ALL: full
NOEXEC: /usr/bin/vim, EXEC: ALL: full
ALL: full" "$(cat "$runs/limited/output")"
