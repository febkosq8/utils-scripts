#!/bin/sh
# Installs xRDP, so a Linux desktop can be opened with Remote Desktop, and allows it on one network interface only.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/remote-desktop.sh | sudo sh -s -- --user <userName> --remote-desktop-session xfce|gnome|kde --remote-desktop-interface <interfaceName> [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.8.0'
title='Remote desktop setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs xRDP, so a Linux desktop can be opened with Remote Desktop, and allows it on one network interface only.'
usage='remote-desktop.sh --user <userName> --remote-desktop-session xfce|gnome|kde --remote-desktop-interface <interfaceName> [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

# The name in the log lines and of the state file.
state_script='remote-desktop'

# <--Febkosq8 loader - start-->
# The same block in every setup script. It loads the shared code from GitHub, as there may be no copy on this machine.

# Prints the time in UTC, such as 25-Dec-2026 17:05:04 UTC, with the month always in English.
utc_time() {
    LC_ALL=C date -u '+%d-%b-%Y %H:%M:%S UTC'
}

# Usage: say_as TAG LEVEL TEXT. Prints one log line.
say_as() {
    printf '[%s] [%s] [%s] %s\n' "$(utc_time)" "$2" "$1" "$3"
}

# Usage: load_say LEVEL TEXT. Prints a line and keeps it for the state file, which does not exist yet.
load_say() {
    load_line=$(say_as core "$1" "$2")
    printf '%s\n' "$load_line"
    load_lines="$load_lines$load_line
"
}

load_fail() {
    say_as core ERROR "Could not load '$load_name' from GitHub: $1" >&2
    exit 1
}

# Usage: load_shared FILE... Stops the script when a file cannot be loaded whole.
load_shared() {
    load_t0=$(date +%s)
    load_name=$1
    load_s=s
    [ $# -gt 1 ] || load_s=
    load_at=0
    load_lines=
    shared_files=
    load_say INFO "Loading '$#' shared file$load_s from GitHub."
    command -v curl >/dev/null 2>&1 || load_fail "curl is not installed."
    # Only this user can write to the new folder, so no one can swap a file.
    load_dir=$(mktemp -d 2>/dev/null) || load_fail "a temporary folder could not be made."
    trap 'rm -rf "$load_dir"' 0
    trap 'exit 1' HUP INT TERM
    for load_name in "$@"; do
        load_at=$((load_at + 1))
        # The script itself can come in through stdin, so curl must not read that.
        load_error=$(curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 10 --max-time 30 -o "$load_dir/$load_name" \
            "https://github.com/febkosq8/utils-scripts/releases/latest/download/$load_name" 2>&1 </dev/null) ||
            load_fail "$(printf '%s\n' "${load_error:-curl failed.}" | head -n 1)"
        [ "$(tail -n 1 "$load_dir/$load_name" 2>/dev/null)" = "# <--Febkosq8 $load_name - end-->" ] ||
            load_fail "the file is not complete."
        load_version=$(sed -n 's/^# Version: //p' "$load_dir/$load_name")
        # shellcheck disable=SC1090 # It was just downloaded.
        . "$load_dir/$load_name"
        shared_files="$shared_files${shared_files:+, }$load_name $load_version"
        load_say INFO "$load_at of $#: $load_name $load_version"
    done
    rm -rf "$load_dir"
    trap - 0 HUP INT TERM
    load_say SUCCESS "Loaded '$#' file$load_s in '$(took "$load_t0")'."
}
# <--Febkosq8 loader - end-->

# Prints the program that starts this desktop, or nothing for a desktop this script does not know.
desktop_session() {
    case $1 in
        xfce) echo xfce4-session ;;
        gnome) echo gnome-session ;;
        kde) echo startplasma-x11 ;;
    esac
}

# xRDP needs an X11 session, and GNOME comes without one since version 49.
gnome_too_new() {
    gnome_version=$(gnome-shell --version 2>/dev/null | tr -dc '0-9.')
    gnome_version=${gnome_version%%.*}
    [ "${gnome_version:-0}" -ge 49 ]
}

check_user() {
    if [ -z "$1" ]; then
        echo "Give the desktop user. The option is --user <userName>."
    elif ! id "$1" >/dev/null 2>&1; then
        printf "User '%s' does not exist.\n" "$1"
    fi
}

check_desktop() {
    session=$(desktop_session "$1")
    if [ -z "$session" ]; then
        echo "Give the desktop with --remote-desktop-session xfce, --remote-desktop-session gnome or --remote-desktop-session kde."
    elif ! command -v "$session" >/dev/null 2>&1; then
        printf "'%s' was not found. Install the '%s' desktop first.\n" "$session" "$1"
    elif [ "$1" = gnome ] && gnome_too_new; then
        echo "xRDP cannot open GNOME 49 or newer. Install the xfce desktop and choose that."
    fi
}

check_interface() {
    if [ -z "$1" ]; then
        echo "Give the network interface to allow with --remote-desktop-interface <interfaceName>. List them with: ip -br link"
    elif ! ip link show dev "$1" >/dev/null 2>&1; then
        printf "Network interface '%s' does not exist. List them with: ip -br link\n" "$1"
    fi
}

# Usage: desktop_of USER. Prints the desktop that the .xsession of USER starts, or nothing when that is not clear. The user controls that
# file, so it is read as the user.
desktop_of() {
    [ -f "$(home_of "$1")/.xsession" ] || return 0
    runuser -u "$1" -- cat "$(home_of "$1")/.xsession" </dev/null 2>/dev/null | awk '
        /^[ \t]*#/ { next }
        /xfce4-session|startxfce4/ { found["xfce"] }
        /gnome-session/ { found["gnome"] }
        /startplasma-x11/ { found["kde"] }
        END { for (name in found) { count++; last = name } if (count == 1) print last }'
}

# Reads the output of "ufw show added". Prints the interface where port 3389 is open now: the one of an earlier run, or else the one of
# your own rules when those name only one. Behind it comes all, or some when only some addresses can connect.
interface_now() {
    ufw_rows 3389 | awk -F '\t' -v mark="$ufw_mark" '
        $3 == "-" || $4 == "-" { next }
        index($5, mark "Remote Desktop over ") == 1 { if (!ours) ours = $3; next }
        index($5, mark) == 1 { next }
        { if (!($3 in who)) { count++; own = $3 } if (who[$3] != "all") who[$3] = $4 }
        END { if (ours) print ours, "all"; else if (count == 1) print own, who[own] }'
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    user=
    desktop=
    interface=
    while [ $# -gt 0 ]; do
        case $1 in
            --user) [ $# -ge 2 ] || fail "--user needs a value."; user=$2; shift 2 ;;
            --remote-desktop-session) [ $# -ge 2 ] || fail "--remote-desktop-session needs a value."; desktop=$2; shift 2 ;;
            --remote-desktop-interface) [ $# -ge 2 ] || fail "--remote-desktop-interface needs a value."; interface=${2%%@*}; shift 2 ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    if [ "$machine_ok" -eq 1 ]; then
        # xRDP listens on every interface, so only a firewall keeps other networks out.
        machine_check "is UFW on and blocking incoming traffic"
        # UFW can answer in the language of the system, so this asks for English.
        if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status verbose | grep -q '^Default: deny (incoming)'; then
            machine_passed "UFW is on and blocks incoming traffic."
        else
            if command -v ufw >/dev/null 2>&1; then
                debug "'ufw status verbose' has no line that starts with 'Default: deny (incoming)'."
            else
                debug "The command 'ufw' was not found."
            fi
            machine_failed "UFW must be on and block incoming traffic. Run firewall.sh first."
        fi
    fi
    machine_check "is there a desktop to open"
    installed=
    debug "Programs looked for: 'xfce4-session', 'gnome-session' and 'startplasma-x11'."
    for name in xfce gnome kde; do
        if [ "$name" = gnome ] && gnome_too_new; then
            debug "GNOME is left out, as xRDP cannot open version '$gnome_version'."
            continue
        fi
        ! command -v "$(desktop_session "$name")" >/dev/null 2>&1 || installed="$installed${installed:+
}$name"
    done
    if [ -n "$installed" ]; then
        machine_passed "desktops found: $(printf '%s\n' "$installed" | paste -sd ' ' -)."
    else
        machine_failed "no desktop was found that xRDP can open. Install xfce or kde first. GNOME works up to version 48."
    fi
    machine_packages "xRDP needs apt or dnf. Arch has it only in the AUR, whose packages Arch does not check, so this script does not install it there." apt-get dnf
    machine_end

    check_given check_user "$user"
    check_given check_desktop "$desktop"
    check_given check_interface "$interface"
    if [ -z "$user" ]; then
        users=$(login_users)
        [ -n "$users" ] || fail "There is no user to log in with. Run create-user.sh first."
        table_rows 'User|ID|Home' "$(printf '%s\n' "$users" | user_rows)"
        choose "User who opens the desktop" "$(only_one "$users")" "$table_body" "$table_head"
        user=$answer
        check check_user "$user"
    else
        from_flag "User who opens the desktop" --user "$user"
    fi
    if [ -z "$desktop" ]; then
        desktop_now=$(desktop_of "$user")
        debug "Desktop in the .xsession of '$user': $(quoted "$desktop_now")."
        if [ -n "$desktop_now" ] && ! printf '%s\n' "$installed" | grep -qxF "$desktop_now"; then
            debug "That desktop cannot be opened here, so it is not the default."
            desktop_now=
        fi
        choose "Desktop to open" "${desktop_now:-$(only_one "$installed")}" "$installed" 'Desktop'
        desktop=$answer
        check check_desktop "$desktop"
    else
        from_flag "Desktop to open" --remote-desktop-session "$desktop"
    fi
    # 1 when your own rule opens the port for some addresses only, and stays the only one.
    own_limit=0
    if [ -z "$interface" ]; then
        # The one that is open now is the default. Without that it is always asked, as this opens a port.
        show_read ufw show added
        open_now=$(ufw show added | interface_now)
        interface=${open_now% *}
        debug "Interface where port 3389 is open now, and for all or some addresses: $(quoted "$open_now")."
        if [ -n "$interface" ] && [ -n "$(check_interface "$interface")" ]; then
            debug "This system has no interface '$interface' now, so it is not the default."
            interface=
        fi
        table_rows 'Interface|State|Addresses' "$(interface_rows)"
        choose "Network interface to open Remote Desktop on. tailscale0 is the safest" "$interface" "$table_body" "$table_head"
        interface=$answer
        check check_interface "$interface"
        [ "$open_now" != "$interface some" ] || own_limit=1
    else
        from_flag "Network interface to open Remote Desktop on" --remote-desktop-interface "$interface"
    fi
    session=$(desktop_session "$desktop")
    debug "User: $user. Desktop: $desktop ($session). Interface: $interface."

    log "Installing xRDP."
    enable_epel
    install_packages xrdp xorgxrdp

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    # A separate session avoids clashes with a desktop that is already open on the screen.
    cat > "$work_dir/xsession" <<EOF
#!/bin/sh
# Written by remote-desktop.sh from $repo
# Running it again for this user replaces this file.
unset DBUS_SESSION_BUS_ADDRESS
unset XDG_RUNTIME_DIR
exec $session
EOF
    # The user controls this folder, so all of this runs as the user. As root, a planted link could lead to any file.
    session_file="$(home_of "$user")/.xsession"
    # Earlier versions wrote the same file without the comment.
    if [ -f "$session_file" ] && ! runuser -u "$user" -- cmp -s - "$session_file" <"$work_dir/xsession" &&
        ! sed '/^# /d' "$work_dir/xsession" | runuser -u "$user" -- cmp -s - "$session_file"; then
        backup="$session_file.$(state_stamp).bak"
        run runuser -u "$user" -- cp -p "$session_file" "$backup" </dev/null || fail "Could not save '$session_file' as '$backup' as user '$user'."
        warn "Old '$session_file' saved as '$backup'."
    elif [ -f "$session_file" ]; then
        debug "'$session_file' has the right commands already, so no copy of it is saved."
    else
        debug "There is no '$session_file' yet, so no copy is saved."
    fi
    user_write "$user" "$session_file" 755 <"$work_dir/xsession" || fail "Could not write '$session_file' as user '$user'."

    if [ "$own_limit" -eq 1 ]; then
        log "Your own rule opens port 3389 on '$interface' for some addresses only. It stays the only one. To open it for all, use --remote-desktop-interface."
    else
        add_rule "allow in on $interface to any port 3389 proto tcp" "Remote Desktop over $interface"
    fi
    remove_old_rules 'Remote Desktop over ' "Remote Desktop over $interface"
    service_state xrdp before
    run systemctl enable --quiet xrdp
    run systemctl restart xrdp
    service_state xrdp after
    warn "Connect to port 3389 through '$interface' and log in as '$user' with their Linux password."
}

main "$@"
