#!/bin/bash
# Test cases: --uninstall of the scripts that change settings. Only what the scripts made goes.
# See base.sh for the other cases of these scripts.

etc_folder=$test_folder/root/etc

#@ latest-git
reset_system
mkdir -p "$etc_folder/apt/sources.list.d"
echo 'URIs: https://ppa.launchpadcontent.net/git-core/ppa/ubuntu' > "$etc_folder/apt/sources.list.d/git-core.sources"
test_case "latest-git --uninstall"
run_script ubuntu latest-git.sh --uninstall
check ubuntu "exit code 0" has_exit_code 0
check ubuntu "the source of the Git team goes" called "add-apt-repository -y -n --remove ppa:git-core/ppa"
check ubuntu "Git stays" not called_like "^apt-get .*\(remove\|install\)"
rm "$etc_folder/apt/sources.list.d/git-core.sources"
backports_source=$etc_folder/apt/sources.list.d/debian-backports.sources
echo '# fus: Debian backports package source' > "$backports_source"
run_script debian latest-git.sh --uninstall
check debian "our source on Debian goes" not test -e "$backports_source"
echo 'Suites: trixie-backports' > "$backports_source"
run_script not-ours latest-git.sh --uninstall
check not-ours "a source of your own stays" test -e "$backports_source"

#@ login-messages
reset_system
ssh_folder=$etc_folder/ssh
test_case "login-messages --uninstall"
run_script made login-messages.sh
run_script removed login-messages.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "our files are gone" equals '' \
    "$(ls "$ssh_folder/sshrc" "$ssh_folder/login-banner.txt" "$ssh_folder"/sshd_config.d/10-login-messages.* 2>/dev/null)"
check removed "a copy of the banner is saved" test -e "$(echo "$ssh_folder"/login-banner.txt.*_UTC.bak)"
check removed "SSH reads its settings again" called_like "^systemctl try-reload-or-restart ssh"

test_case "login-messages --uninstall: an own sshrc stays, and so does everything when SSH has a problem"
echo mine > "$ssh_folder/sshrc"
run_script own-file login-messages.sh --uninstall
check own-file "the own sshrc stays" equals mine "$(cat "$ssh_folder/sshrc")"
echo '# fus: login messages' > "$ssh_folder/sshd_config.d/10-login-messages.conf"
fake sshd 'exit 1'
run_script refused login-messages.sh --uninstall
check refused "exit code 1" has_exit_code 1
check refused "our settings are back" test -e "$ssh_folder/sshd_config.d/10-login-messages.conf"
check refused "SSH is not reloaded" not called_like "try-reload-or-restart"

#@ quiet-messages
reset_system
printf '%s\n' '# pam_motd.so shows the text' 'session optional pam_motd.so motd=x' '-session optional pam_motd.so' \
    '#session optional pam_motd.so noupdate' > "$etc_folder/pam.d/sshd"
cp "$etc_folder/pam.d/sshd" "$test_folder/pam-before"
test_case "quiet-messages --uninstall"
run_script made quiet-messages.sh
check made "the text is off" not file_has "$etc_folder/pam.d/sshd" "^-*session"
run_script removed quiet-messages.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "a warning about the line that you turned off" shows "WARN.*turned off by hand or by an earlier version"
check removed "the file is as it was before" cmp "$test_folder/pam-before" "$etc_folder/pam.d/sshd"
check removed "the news is on again" called "pro config set apt_news=true"

#@ auto-updates
reset_system
systemd_folder=$etc_folder/systemd/system
test_case "auto-updates --uninstall"
run_script made auto-updates.sh
mkdir -p "$systemd_folder/apt-daily.timer.d"
echo mine > "$systemd_folder/apt-daily.timer.d/mine.conf"
run_script removed auto-updates.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "our settings are gone" not test -e "$etc_folder/apt/apt.conf.d/52auto-updates"
check removed "our times are gone" not test -e "$systemd_folder/apt-daily-upgrade.timer.d/override.conf"
check removed "a file of your own stays" equals mine.conf "$(ls "$systemd_folder/apt-daily.timer.d")"
check removed "the timers of the system stay on" called "systemctl start apt-daily.timer apt-daily-upgrade.timer"
check removed "a warning about security updates" shows "WARN.*do not install by themselves anymore, also not the security"
fake apt-config "echo 'APT::Periodic::Unattended-Upgrade \"1\";'"
# The package was removed by hand before, so its service is missing.
fake systemctl '[ "$1" != try-restart ]'
run_script still-on auto-updates.sh --uninstall
check still-on "a missing service does not stop it" has_exit_code 0
check still-on "it says when the system still installs them" shows "WARN.*The system's own settings still install updates"

#@ auto-updates
use_system fedora dnf
dnf_settings=$etc_folder/dnf/automatic.conf
mkdir "$etc_folder/dnf"
test_case "auto-updates --uninstall: on Fedora"
run_script made auto-updates.sh
echo '# mine' >> "$dnf_settings"
run_script removed auto-updates.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "the timer is off" called "systemctl disable --now dnf5-automatic.timer"
check removed "our part is gone" not file_has "$dnf_settings" "fus: \|apply_updates"
check removed "your own line stays" file_has "$dnf_settings" "^# mine$"

#@ auto-updates
use_system arch pacman
test_case "auto-updates --uninstall: on Arch"
run_script made auto-updates.sh
run_script removed auto-updates.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "the timer is off" called "systemctl disable --now auto-updates.timer"
check removed "the service and the timer are gone" equals '' "$(ls "$etc_folder/systemd/system")"
