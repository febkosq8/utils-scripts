#!/bin/sh
# Shows a short system summary at SSH login. login-messages.sh installs this file as /etc/ssh/sshrc.
# Run it again at any time with: LOGIN_SUMMARY_FORCE=1 sh /etc/ssh/sshrc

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

# Usage: count_logs PATTERN JOURNALCTL_OPTIONS
count_logs() {
    pattern=$1
    shift
    journalctl "$@" --since '24 hours ago' --no-pager --quiet 2>/dev/null | grep -Eic "$pattern"
}

# Usage: print_alert NAME COUNT TEXT COMMAND
alerts=0
print_alert() {
    [ "$2" -gt 0 ] || return 0
    printf '  %sALERT%s %-12s %s %s (run: %s)\n' "$color_alert" "$color_reset" "$1" "$2" "$3" "$4"
    alerts=$((alerts + 1))
}

loading 'Reading session...'
user=$(id -un)
remote_ip=${SSH_CONNECTION:-manual/local}
remote_ip=${remote_ip%% *}
# In UTC, such as 25-Dec-2026 17:05:04 UTC. With -F, last also shows the seconds and the year.
last_login=$(LC_ALL=C TZ=UTC last -F -i -n 2 "$user" 2>/dev/null | awk -v user="$user" '
    NR == 2 && $1 == user { printf "%s %02d-%s-%s %s UTC\n", $3, $6, $5, $8, $7 }')
last_ip=${last_login%% *}
last_time=${last_login#* }

loading 'Reading system...'
os_name=$(. /etc/os-release 2>/dev/null && printf '%s' "$PRETTY_NAME")
disk=$(df -h / | awk 'NR == 2 { print $3 " / " $2 " (" $5 ")" }')
memory=$(free -h | awk '/^Mem:/ { print $3 " / " $2 }')
sessions=$(who | wc -l | tr -d ' ')
if banned=$(fail2ban-client get sshd banip 2>/dev/null); then
    banned=$(printf '%s' "$banned" | wc -w | tr -d ' ')
else
    banned='unknown (needs root)'
fi

loading 'Reading logs...'
ssh_count=$(count_logs 'failed|invalid|refused' -u ssh -u sshd)
ban_count=$(count_logs '(^|[^a-z0-9])(un)?ban ' -u fail2ban)
firewall_count=$(count_logs 'ufw.*(block|deny|reject)' -k)
upgrade_count=$(count_logs 'error|warning|failed' -u unattended-upgrades)
loading ''

printf '\r%sSSH Login Summary%s\n' "$color_heading" "$color_reset"
print_heading 'Session'
print_row 'User' "$user"
print_row 'Host' "$(uname -n)"
print_row 'Remote IP' "$remote_ip"
print_row 'Last Login' "${last_time:-none}"
print_row 'Last Login IP' "${last_ip:-none}"
print_row 'OS' "${os_name:-unknown}"
print_row 'Kernel' "$(uname -srm)"

print_heading 'System'
print_row 'Uptime' "$(uptime -p 2>/dev/null || echo unknown)"
print_row 'Disk /' "$disk"
print_row 'Memory' "$memory"
print_row 'Sessions' "$sessions"
print_row 'SSH Jail Entries' "$banned"

print_heading 'Alerts - Last 24 Hours'
print_alert 'SSH' "$ssh_count" 'failed logins to review' sshreview
print_alert 'Fail2Ban' "$ban_count" 'ban/unban actions to review' fail2banreview
print_alert 'Firewall' "$firewall_count" 'blocked connections to review' ufwreview
print_alert 'Upgrades' "$upgrade_count" 'warnings or errors to review' upgradereview
if ! id -Gn | grep -Eqw 'root|adm|wheel|systemd-journal'; then
    printf '  %sUNKNOWN%s this user cannot read system logs\n' "$color_alert" "$color_reset"
elif [ "$alerts" -eq 0 ]; then
    printf '  %sOK%s nothing to review\n' "$color_ok" "$color_reset"
fi
echo
