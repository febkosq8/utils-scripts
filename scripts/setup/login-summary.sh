#!/bin/sh
# fus: login summary
# Managed by fus: https://github.com/febkosq8/utils-scripts
# Manual changes to this file will be lost at the next sync run.
# Shows a short system summary at SSH login, as /etc/ssh/sshrc.
# Run it again at any time with: LOGIN_SUMMARY_FORCE=1 sh /etc/ssh/sshrc

# With this file in place, sshd leaves the X11 key to it, as "man sshd" says. Without this step X11 forwarding fails.
if [ -n "${DISPLAY:-}" ] && [ -n "${SSH_CONNECTION:-}" ] && [ ! -t 0 ] && command -v xauth >/dev/null 2>&1 && read -r proto cookie; then
    case $DISPLAY in
        localhost:*) printf 'add unix:%s %s %s\n' "${DISPLAY#localhost:}" "$proto" "$cookie" ;;
        *) printf 'add %s %s %s\n' "$DISPLAY" "$proto" "$cookie" ;;
    esac | xauth -q -
fi

# Print nothing for file copies and single commands, because extra text would break them.
if [ ! -t 1 ] || [ -n "${SSH_ORIGINAL_COMMAND:-}" ]; then
    exit 0
fi
if [ -z "${SSH_CONNECTION:-}" ] && [ "${LOGIN_SUMMARY_FORCE:-0}" != 1 ]; then
    exit 0
fi

color_alert=
color_ok=
color_heading=
color_reset=
if [ "${TERM:-dumb}" != dumb ]; then
    color_alert=$(printf '\033[1;31m')
    color_ok=$(printf '\033[1;32m')
    color_heading=$(printf '\033[1;36m')
    color_reset=$(printf '\033[0m')
fi

print_heading() {
    printf '\n%s== %s ==%s\n' "$color_heading" "$1" "$color_reset"
}

print_row() {
    printf '  %-18s %s\n' "$1" "$2"
}

loading() {
    [ "${TERM:-dumb}" = dumb ] || printf '\r  %-40s' "$1"
}

# Some of this needs root. That only works here when sudo asks for no password.
use_sudo=0
can_read_journal=1
if [ "$(id -u)" -ne 0 ]; then
    if sudo -n true >/dev/null 2>&1; then
        use_sudo=1
    elif ! id -Gn | grep -Eqw 'adm|wheel|systemd-journal'; then
        # journalctl then shows only this user's own lines, without an error.
        can_read_journal=0
    fi
fi
as_root() {
    if [ "$use_sudo" -eq 1 ]; then sudo -n "$@"; else "$@"; fi 2>/dev/null
}

# Usage: count_logs PATTERN LOG_FILE JOURNALCTL_OPTIONS... Counts the lines of the last 24 hours in the journal, and in LOG_FILE
# and the file before it when they exist. Prints unknown when one of them cannot be read.
since=$(date -d '24 hours ago' '+%Y-%m-%d %H:%M:%S')
count_logs() {
    pattern=$1
    log_file=$2
    shift 2
    log_dir=${log_file%/*}
    if [ "$can_read_journal" -eq 0 ] || ! lines=$(as_root journalctl "$@" --since '24 hours ago' --no-pager --quiet) ||
        { [ -d "$log_dir" ] && ! as_root test -x "$log_dir"; }; then
        echo unknown
        return 0
    fi
    for part in "$log_file.1" "$log_file"; do
        as_root test -e "$part" || continue
        # shellcheck disable=SC2016 # awk reads $0.
        more=$(as_root awk -v since="$since" '/^[0-9]/ && $0 >= since' "$part") || { echo unknown; return 0; }
        lines="$lines
$more"
    done
    printf '%s\n' "$lines" | grep -Eic "$pattern"
}

# Usage: print_alert NAME COUNT TEXT COMMAND
alerts=0
print_alert() {
    if [ "$2" = unknown ]; then
        printf '  %sUNKNOWN%s %-10s this user cannot read the log (run: %s)\n' "$color_alert" "$color_reset" "$1" "$4"
        alerts=$((alerts + 1))
        return 0
    fi
    [ "$2" -gt 0 ] || return 0
    printf '  %sALERT%s %-12s %s %s (run: %s)\n' "$color_alert" "$color_reset" "$1" "$2" "$3" "$4"
    alerts=$((alerts + 1))
}

# The short commands, such as ssh-review, come from shell-profile.sh. Without them, the rows name commands that every system has.
case ${SHELL:-} in */zsh) shell_settings=$HOME/.zshrc ;; *) shell_settings=$HOME/.bashrc ;; esac
if grep -qs '^alias ssh-review=' "$shell_settings"; then
    review_ssh=ssh-review review_bans=fail2ban-review review_firewall=ufw-review review_upgrades=upgrade-review
else
    review_ssh='sudo journalctl --since -24h -u ssh -u sshd'
    review_bans='sudo journalctl --since -24h -u fail2ban'
    [ ! -e /var/log/fail2ban.log ] || review_bans='sudo less /var/log/fail2ban.log'
    review_firewall='sudo journalctl --since -24h -k -g ufw'
    review_upgrades='sudo journalctl --since -24h -u apt-daily-upgrade -u dnf-automatic -u dnf5-automatic -u auto-updates'
    [ ! -d /var/log/unattended-upgrades ] || review_upgrades='sudo less /var/log/unattended-upgrades/unattended-upgrades.log'
fi

loading 'Reading session...'
user=$(id -un)
remote_ip=${SSH_CONNECTION:-manual/local}
remote_ip=${remote_ip%% *}
# In UTC, such as 25-Dec-2026 17:05:04 UTC. With -F, last also shows the seconds and the year.
last_login=$(LC_ALL=C TZ=UTC last -F -i -n 2 "$user" 2>/dev/null | awk -v user="$user" '
    NR == 2 && $1 == user { printf "%s %02d-%s-%s %s UTC\n", $3, $6, $5, $8, $7 }')
# Newer systems, such as Debian 13, come without last.
command -v last >/dev/null 2>&1 || last_login='unknown unknown'
last_ip=${last_login%% *}
last_time=${last_login#* }

loading 'Reading system...'
os_name=$(. /etc/os-release 2>/dev/null && printf '%s' "$PRETTY_NAME")
disk=$(df -h / | awk 'NR == 2 { print $3 " / " $2 " (" $5 ")" }')
memory=$(free -h | awk '/^Mem:/ { print $3 " / " $2 }')
sessions=$(who | wc -l | tr -d ' ')
if banned=$(as_root fail2ban-client get sshd banip); then
    banned=$(printf '%s' "$banned" | wc -w | tr -d ' ')
else
    banned='unknown (needs root)'
fi

loading 'Reading logs...'
ssh_count=$(count_logs 'failed|invalid|refused' /dev/null -u ssh -u sshd)
# Fail2Ban writes to its own file, unless its settings name the journal.
ban_count=$(count_logs '\] (un)?ban ' /var/log/fail2ban.log -u fail2ban)
firewall_count=$(count_logs 'ufw.*(block|deny|reject)' /dev/null -k)
# Whole words, so a package such as libgpg-error does not count.
upgrade_count=$(count_logs '(^|[^a-z0-9-])(errors?|warnings?|critical|failed)([^a-z0-9-]|$)' /var/log/unattended-upgrades/unattended-upgrades.log \
    -u apt-daily-upgrade -u dnf-automatic -u dnf5-automatic -u auto-updates)
loading ''

printf '\r%sSSH Login Summary%s\n' "$color_heading" "$color_reset"
print_heading 'Session'
print_row 'User' "$user"
print_row 'Host' "$(uname -n)"
print_row 'Remote IP' "$remote_ip"
print_row 'Last Login' "${last_time:-<none>}"
print_row 'Last Login IP' "${last_ip:-<none>}"
print_row 'OS' "${os_name:-unknown}"
print_row 'Kernel' "$(uname -srm)"

print_heading 'System'
print_row 'Uptime' "$(uptime -p 2>/dev/null || echo unknown)"
print_row 'Disk /' "$disk"
print_row 'Memory' "$memory"
print_row 'Sessions' "$sessions"
print_row 'SSH Jail Entries' "$banned"

print_heading 'Alerts - Last 24 Hours'
print_alert 'SSH' "$ssh_count" 'failed logins to review' "$review_ssh"
print_alert 'Fail2Ban' "$ban_count" 'ban/unban actions to review' "$review_bans"
print_alert 'Firewall' "$firewall_count" 'blocked connections to review' "$review_firewall"
print_alert 'Upgrades' "$upgrade_count" 'warnings or errors to review' "$review_upgrades"
if [ "$alerts" -eq 0 ]; then
    printf '  %sOK%s nothing to review\n' "$color_ok" "$color_reset"
fi
echo