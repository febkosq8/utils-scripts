#!/bin/sh
# Turns on UFW. It blocks incoming traffic, except SSH on the chosen network interfaces.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/firewall.sh | sudo sh -s -- [--interface NAME] [--forward-tailscale] [--defaults] [--verbose] [--state-dir DIR]
set -eu

version='1.1.0'
title='Firewall setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Turns on UFW. It blocks incoming traffic, except SSH on the chosen network interfaces.'
usage='firewall.sh [--interface NAME] [--forward-tailscale] [--defaults] [--verbose] [--state-dir DIR] [--help]'

# Lines look like [HH:MM:SS] [LEVEL] [script] message. ERROR goes to stderr. DEBUG shows only with --verbose.
# Everything a run prints is also copied to a state file, for debugging: /var/log/febkosq8-utils-scripts
# as root, or ~/.local/state/febkosq8-utils-scripts otherwise. The last 10 runs of each script are kept.
state_script='firewall'
state_file=
state_t0=$(date +%s)
verbose=0

say() {
    printf '[%s] [%s] [%s] %s\n' "$(date +%H:%M:%S)" "$1" "$state_script" "$2"
}

log() {
    say INFO "$*"
}

success() {
    say SUCCESS "$*"
}

warn() {
    say WARN "$*"
}

debug() {
    if [ "$verbose" -eq 1 ]; then
        say DEBUG "$*"
    elif [ -n "$state_file" ]; then
        say DEBUG "$*" >>"$state_file"
    fi
}

fail() {
    say ERROR "$*" >&2
    exit 1
}

# Usage: took START. Prints the time since START (from date +%s), such as 1m 12s.
took() {
    took_s=$(($(date +%s) - $1))
    if [ "$took_s" -ge 60 ]; then printf '%sm %ss' $((took_s / 60)) $((took_s % 60)); else printf '%ss' "$took_s"; fi
}

# Prints a time stamp such as 25-Dec-2026_01-15-30, with the month always in English.
state_stamp() {
    LC_ALL=C date +%d-%b-%Y_%H-%M-%S
}

# Usage: state_start "$@". Answers --help, reads --state-dir, starts the state file and prints the title.
state_start() {
    state_given_dir=
    state_prev=
    for state_arg in "$@"; do
        if [ "$state_prev" = --state-dir ]; then
            state_given_dir=$state_arg
            case $state_arg in ''|-*) fail "--state-dir needs a folder." ;; esac
        elif [ "$state_arg" = -h ] || [ "$state_arg" = --help ]; then
            state_info
            printf '\nUsage: %s\n' "$usage"
            exit 0
        fi
        state_prev=$state_arg
    done
    [ "$state_prev" != --state-dir ] || fail "--state-dir needs a folder."
    state_copying=0
    state_open "$@"
    state_info
    printf '%-10s : %s\n' 'State file' "${state_file:-none}"
    state_flush
}

# Prints the name, title, description, version and repository of this script.
state_info() {
    printf '%-10s : %s\n' Script "$state_script.sh" Title "$title" Desc "$desc" Version "$version" Repo "$repo"
}

# Creates an empty state file, $state_new, in $state_dir. If the name is taken, it tries the next second.
state_create() {
    # The umask makes a new folder 0700 and the file 0600. A folder that is already there keeps its mode.
    (umask 077 && mkdir -p "$state_dir") || return 1
    while :; do
        state_new=$state_dir/$state_script-$(state_stamp).log
        # set -C refuses a file that is already there, but still opens pipes and devices, so check for those too.
        if [ ! -e "$state_new" ] && [ ! -L "$state_new" ] && (umask 077 && set -C && : >"$state_new") 2>/dev/null; then
            # shellcheck disable=SC3067 # dash, bash and busybox all have -O.
            [ -f "$state_new" ] && [ ! -L "$state_new" ] && [ -O "$state_new" ]
            return
        fi
        [ -e "$state_new" ] || [ -L "$state_new" ] || return 1
        sleep 1
    done
}

# Starts the state file and copies everything the script prints into it.
state_open() {
    if [ -n "$state_given_dir" ]; then
        case $state_given_dir in /*) ;; *) state_given_dir=$PWD/$state_given_dir ;; esac
        state_dir=$state_given_dir
    elif [ "$(id -u)" -eq 0 ]; then
        state_dir=/var/log/febkosq8-utils-scripts
    else
        state_dir=${XDG_STATE_HOME:-$HOME/.local/state}/febkosq8-utils-scripts
    fi
    if ! state_create; then
        [ -z "$state_given_dir" ] || fail "Cannot write state files to $state_dir. Choose another folder with --state-dir DIR."
        return 0
    fi
    state_tmp=$(mktemp -d) && mkfifo "$state_tmp/out" "$state_tmp/err" || return 0
    state_file=$state_new
    printf '%s\n%s.sh %s\n%s\nArgs: %s\nHost: %s\nOS: %s\nUser: %s\nStart: %s\n\n' "$title" "$state_script" "$version" "$repo" "$*" \
        "$(uname -n)" "$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null | tr -d '"')" "$(id -un)" \
        "$(state_stamp)" >>"$state_file"
    # In a shared folder the old link and files can belong to another user. That must not stop the script.
    ln -sfn "${state_file##*/}" "$state_dir/$state_script-latest.log" 2>/dev/null || :
    # Newest first by file time, as the names do not sort by date.
    # shellcheck disable=SC2010,SC2012 # The names are this script's own, with no odd characters.
    ls -t "$state_dir" | grep -x "$state_script-[0-9]\{2\}-[A-Z][a-z]\{2\}-[0-9]\{4\}_[0-9]\{2\}-[0-9]\{2\}-[0-9]\{2\}\.log" | tail -n +11 |
        while IFS= read -r state_old; do rm -f "$state_dir/$state_old" 2>/dev/null || :; done
    state_copy
    trap state_end 0
    trap 'exit 1' HUP INT TERM
}

# Copies all output from now on to the state file, through the two pipes in $state_tmp.
state_copy() {
    # Two copies, so errors still reach the screen on stderr.
    (trap '' HUP INT TERM && exec tee -a "$state_file") <"$state_tmp/out" &
    state_tee_out=$!
    (trap '' HUP INT TERM && exec tee -a "$state_file" >&2) <"$state_tmp/err" &
    state_tee_err=$!
    exec 3>&1 4>&2 >"$state_tmp/out" 2>"$state_tmp/err"
    state_copying=1
    rm -rf "$state_tmp"
}

# Stops copying, once everything printed so far is on the screen and in the state file.
state_stop() {
    [ "$state_copying" -eq 1 ] || return 0
    state_copying=0
    exec 1>&3 2>&4 3>&- 4>&-
    wait "$state_tee_out" "$state_tee_err" || :
}

# Waits until everything printed so far is on the screen. Call it before anything that writes to /dev/tty,
# as that skips the pipes and would show up first.
state_flush() {
    [ "$state_copying" -eq 1 ] || return 0
    state_stop
    if state_tmp=$(mktemp -d) && mkfifo "$state_tmp/out" "$state_tmp/err"; then
        state_copy
    else
        warn "Cannot make a temporary folder. The rest of the output is not in the state file."
    fi
}

# Usage: state_end [EXIT_CODE]. Runs on exit: prints the run time and closes the state file.
state_end() {
    state_rc=${1:-$?}
    if [ "$state_rc" -eq 0 ]; then
        state_line=$(say SUCCESS "Finished in $(took "$state_t0").")
    else
        state_line=$(say ERROR "Failed after $(took "$state_t0"), exit code $state_rc.")
    fi
    if [ -n "$state_file" ]; then
        state_stop
        say INFO "State file: $state_file" | tee -a "$state_file"
        printf '%s\n\nExit code: %s\nEnd: %s\nRun time: %s\n' "$state_line" "$state_rc" \
            "$(state_stamp)" "$(took "$state_t0")" >>"$state_file"
    fi
    if [ "$state_rc" -eq 0 ]; then printf '%s\n' "$state_line"; else printf '%s\n' "$state_line" >&2; fi
}

install_packages() {
    if command -v apt-get >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
        DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" </dev/null
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y "$@" </dev/null
    elif command -v pacman >/dev/null 2>&1; then
        pacman -S --needed --noconfirm "$@" </dev/null
    else
        fail "This script supports apt, dnf and pacman. Install this by hand: $*"
    fi
}

# Questions need a terminal. Without one, or with --defaults, the default answer is used.
can_ask() {
    [ "$defaults" -eq 0 ] && ( : </dev/tty ) 2>/dev/null
}

# Usage: find_problem CHECK VALUE. CHECK is a function that prints what is wrong with VALUE, or nothing.
# The text goes into $problem. Options and questions share the CHECK functions.
find_problem() {
    case $2 in
        # Such as an arrow key, or a new line that would hide the rest from a check.
        *[[:cntrl:]]*) problem="Use plain text only, without arrow keys or new lines." ;;
        *) problem=$("$1" "$2") ;;
    esac
}

# Usage: check CHECK VALUE. Stops the script when VALUE is wrong.
check() {
    find_problem "$1" "$2"
    [ -z "$problem" ] || fail "$problem"
}

# Usage: check_given CHECK VALUE. The same, for an option that may have been left out.
check_given() {
    [ -z "$2" ] || check "$1" "$2"
}

# Usage: ask QUESTION DEFAULT CHECK. Asks again until CHECK finds nothing wrong. The reply goes into $answer.
ask() {
    if ! can_ask; then
        answer=$2
        check "$3" "$answer"
        return 0
    fi
    while :; do
        state_flush
        printf '%s%s: ' "$1" "${2:+ [$2]}" >/dev/tty
        read -r answer </dev/tty || fail "The terminal sent no more input."
        answer=${answer:-$2}
        find_problem "$3" "$answer"
        [ -n "$problem" ] || break
        say ERROR "$problem" >&2
    done
    debug "Answer to \"$1\": ${answer:-none}"
}

check_yes() {
    case $1 in
        [Yy]|[Yy][Ee][Ss]|[Nn]|[Nn][Oo]) ;;
        *) printf 'Answer y for yes or n for no, not: %s\n' "$1" ;;
    esac
}

# Usage: ask_yes QUESTION DEFAULT. DEFAULT is y or n. $answer becomes 1 for yes or 0 for no.
ask_yes() {
    ask "$1 (y/n)" "$2" check_yes
    case $answer in [Yy]*) answer=1 ;; *) answer=0 ;; esac
}

# Usage: tick QUESTION TICKED ENTRIES CHECK. Shows a list where several entries can be ticked. TICKED has the values that
# start ticked. ENTRIES has one entry per line: the value, then a text. The ticked values go into $answer.
tick() {
    tick_on=" $2 "
    tick_entries=$3
    tick_count=$(printf '%s\n' "$3" | wc -l | tr -d ' ')
    while :; do
        if can_ask; then
            state_flush
            if tick_start; then
                tick_keys "$1"
                tick_restore
                trap state_end 0
            else
                tick_numbers "$1"
            fi
        fi
        answer=
        for tick_name in $(printf '%s\n' "$3" | cut -d ' ' -f 1); do
            case $tick_on in *" $tick_name "*) answer="$answer${answer:+ }$tick_name" ;; esac
        done
        find_problem "$4" "$answer"
        [ -n "$problem" ] || break
        can_ask || fail "$problem"
        say ERROR "$problem" >&2
    done
    ! can_ask || debug "Ticked for \"$1\": ${answer:-none}"
}

# Lets the script read single keys. Returns 1 when this terminal cannot do that, or is too small for the list.
tick_start() {
    case ${TERM:-dumb} in dumb|unknown) return 1 ;; esac
    tick_size=$(stty size </dev/tty 2>/dev/null) && tick_tty=$(stty -g </dev/tty 2>/dev/null) || return 1
    # Some terminals, such as serial ones, report a size of 0.
    [ "${tick_size% *}" -eq 0 ] || [ "${tick_size% *}" -gt $((tick_count + 2)) ] || return 1
    [ "${tick_size#* }" -eq 0 ] || [ "${tick_size#* }" -gt 26 ] || return 1
    trap 'state_rc=$?; tick_restore; state_end "$state_rc"' 0
    trap 'exit 1' HUP INT TERM
    # A read ends after a second without a key, so a signal never has to wait for one.
    if ! stty -icanon -echo min 0 time 10 susp undef </dev/tty 2>/dev/null; then
        tick_restore
        trap state_end 0
        return 1
    fi
    printf '\033[?25l' >/dev/tty
}

# Puts the terminal back as it was, with the cursor visible.
tick_restore() {
    { stty "$tick_tty" </dev/tty && printf '\033[?25h' >/dev/tty; } 2>/dev/null || :
}

# Prints the rows: numbered when tick_at is 0, or else with a pointer at row tick_at.
tick_rows() {
    tick_n=0
    while read -r tick_name tick_text; do
        tick_n=$((tick_n + 1))
        tick_mark=' ' tick_head=' '
        case $tick_on in *" $tick_name "*) tick_mark=x ;; esac
        if [ "$tick_at" -eq 0 ]; then tick_head="$tick_n)"; elif [ "$tick_at" -eq "$tick_n" ]; then tick_head='>'; fi
        # A row that wraps would break the redraw, so the text is cut to fit.
        printf '%3s [%s] %-15s %.*s\n' "$tick_head" "$tick_mark" "$tick_name" "$tick_width" "$tick_text"
    done <<EOF
$tick_entries
EOF
}

# Usage: tick_flip ROW. Ticks the row, or unticks it.
tick_flip() {
    tick_name=$(printf '%s\n' "$tick_entries" | awk -v at="$1" 'NR == at { print $1 }')
    case $tick_on in
        *" $tick_name "*) tick_on="${tick_on%%" $tick_name "*} ${tick_on#*" $tick_name "}" ;;
        *) tick_on="$tick_on$tick_name " ;;
    esac
}

tick_keys() {
    tick_esc=$(printf '\033') tick_cr=$(printf '\r') tick_eot=$(printf '\004')
    tick_at=1
    tick_seq=
    printf '%s\nArrow keys move, Space ticks, Enter accepts.\n' "$1" >/dev/tty
    while :; do
        tick_width=$(stty size </dev/tty 2>/dev/null | cut -d ' ' -f 2)
        [ "${tick_width:-0}" -gt 26 ] || tick_width=80
        tick_width=$((tick_width - 26))
        tick_rows >/dev/tty
        while :; do
            # The x keeps a new line, which $() would drop. Without a key, only the x comes back.
            tick_key=$(dd bs=1 count=1 </dev/tty 2>/dev/null && echo x) || fail "The terminal was closed."
            tick_key=${tick_key%x}
            tick_seq=${tick_key:+$tick_seq$tick_key}
            case $tick_seq in
                # Part of an arrow key. The rest follows.
                "$tick_esc"|"${tick_esc}["|"${tick_esc}O") continue ;;
                "${tick_esc}[A"|"${tick_esc}OA") tick_at=$((tick_at > 1 ? tick_at - 1 : tick_count)) ;;
                "${tick_esc}[B"|"${tick_esc}OB") tick_at=$((tick_at < tick_count ? tick_at + 1 : 1)) ;;
                ' ') tick_flip "$tick_at" ;;
                "$tick_cr"|'
') return 0 ;;
                "$tick_eot") fail "The terminal sent no more input." ;;
                *) tick_seq=; continue ;;
            esac
            tick_seq=
            break
        done
        # Up to the first row, then clear from there down.
        printf '\033[%sA\r\033[J' "$tick_count" >/dev/tty
    done
}

check_tick_numbers() {
    case $1 in
        *[!0-9\ ]*) ;;
        *)
            for tick_n in $1; do
                case $tick_n in
                    0*|????*) tick_n=0; break ;;
                    *) [ "$tick_n" -le "$tick_count" ] || { tick_n=0; break; } ;;
                esac
            done
            [ "${tick_n:-1}" = 0 ] || return 0 ;;
    esac
    printf 'Enter numbers from 1 to %s, separated by spaces, not: %s\n' "$tick_count" "$1"
}

# The same list for a terminal without single keys. Typed numbers tick and untick.
tick_numbers() {
    tick_at=0
    tick_width=200
    while :; do
        tick_rows
        ask "$1. Numbers to tick or untick. Enter accepts" '' check_tick_numbers
        [ -n "$answer" ] || return 0
        for tick_n in $answer; do tick_flip "$tick_n"; done
    done
}

# Lists the network interfaces and their addresses, without the ones of containers and virtual machines.
interfaces_list() {
    ip -br addr show | awk '{ sub(/@.*/, "", $1) } $1 != "lo" && $1 !~ /^(veth|fwbr|fwpr|fwln|tap[0-9]+i)/ { print }'
}

check_interfaces() {
    set -f
    [ -n "$1" ] || echo "Choose at least one network interface. The option is --interface NAME."
    for interface in $1; do
        ip link show dev "$interface" >/dev/null 2>&1 && continue
        printf 'Network interface %s does not exist. List them with: ip -br link\n' "$interface"
        return 0
    done
}

# Usage: remove_old_rules PREFIX KEPT. Rules this script added before have a comment that starts with PREFIX.
# Each one whose comment is not a line of KEPT is removed, so a changed port or interface leaves nothing behind.
remove_old_rules() {
    prefix=$1
    kept=$2
    ufw show added | while IFS= read -r line; do
        case $line in
            "ufw "*" comment '$prefix"*"'") ;;
            *) continue ;;
        esac
        note=${line#*" comment '"}
        note=${note%"'"}
        ! printf '%s\n' "$kept" | grep -qxF -- "$note" || continue
        rule=${line#ufw }
        rule=${rule%" comment '"*}
        log "Removing the old rule: $note."
        # The rule is plain words such as "allow in on eth0 to any port 22 proto tcp", so splitting it is safe.
        # shellcheck disable=SC2086
        case $rule in
            "route "*) ufw route delete ${rule#route } ;;
            *) ufw delete $rule ;;
        esac
    done
}

main() {
    state_start "$@"
    defaults=0
    interfaces=
    forward=
    while [ $# -gt 0 ]; do
        case $1 in
            --interface) [ $# -ge 2 ] || fail "--interface needs a value."; interfaces="$interfaces ${2%%@*}"; shift 2 ;;
            --forward-tailscale) forward=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done

    [ "$(id -u)" -eq 0 ] || fail "Run this script as root (use sudo)."
    command -v sshd >/dev/null 2>&1 || fail "OpenSSH server is not installed."
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --quiet --state 2>/dev/null; then
        fail "firewalld is already running. Two firewalls clash. To use UFW instead, run: sudo systemctl disable --now firewalld"
    fi

    default_interface=$(ip route show default | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')
    default_interface=${default_interface%%@*}
    has_tailscale=0
    ! ip link show dev tailscale0 >/dev/null 2>&1 || has_tailscale=1
    debug "Default interface: ${default_interface:-none}. Tailscale found: $has_tailscale."

    check_given check_interfaces "${interfaces# }"
    if [ "$forward" = 1 ]; then
        [ "$has_tailscale" -eq 1 ] || fail "--forward-tailscale needs Tailscale. Run tailscale.sh first."
        [ -n "$default_interface" ] || fail "--forward-tailscale needs a default route."
    fi

    if [ -z "$interfaces" ]; then
        suggested=$default_interface
        [ "$has_tailscale" -eq 0 ] || suggested="$suggested tailscale0"
        tick "Network interfaces to allow SSH on" "$suggested" "$(interfaces_list)" check_interfaces
        interfaces=$answer
    fi
    if [ -z "$forward" ]; then
        forward=0
        # Tailscale traffic can only be passed on when there is a main network.
        if [ "$has_tailscale" -eq 1 ] && [ -n "$default_interface" ]; then
            ask_yes "Let Tailscale devices reach the main network?" n
            forward=$answer
        fi
    fi
    debug "Interfaces: ${interfaces# }. Forward Tailscale: $forward."

    # Read the ports from SSH itself, so the running SSH port is always allowed.
    mkdir -p /run/sshd
    ssh_ports=$(sshd -T | awk 'tolower($1) == "port" { print $2 }' | sort -u)
    [ -n "$ssh_ports" ] || fail "Could not read the SSH port. The firewall was not changed."
    debug "SSH ports: $(printf "%s\n" "$ssh_ports" | paste -sd, -)."

    if ! command -v ufw >/dev/null 2>&1; then
        log "Installing UFW."
        install_packages ufw
    fi

    # New rules go in before old ones go out, so SSH stays open the whole time.
    ssh_kept=
    for interface in $interfaces; do
        for port in $ssh_ports; do
            log "Allowing SSH on $interface, port $port."
            ufw allow in on "$interface" to any port "$port" proto tcp comment "SSH over $interface on port $port"
            ssh_kept="$ssh_kept
SSH over $interface on port $port"
        done
    done
    forward_kept=
    if [ "$forward" -eq 1 ]; then
        log "Allowing traffic from Tailscale to $default_interface."
        ufw route allow in on tailscale0 out on "$default_interface" comment "Forward Tailscale to $default_interface"
        forward_kept="Forward Tailscale to $default_interface"
    fi
    remove_old_rules 'SSH over ' "$ssh_kept"
    remove_old_rules 'Forward Tailscale to ' "$forward_kept"

    ufw default deny incoming
    ufw default allow outgoing
    ufw --force enable
    systemctl enable --quiet ufw.service
    ufw status verbose
    warn "Keep this session open and test SSH from a new terminal."
}

main "$@"
