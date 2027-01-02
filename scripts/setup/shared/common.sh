#!/bin/sh
# Log lines, errors, run time and the state file. Also two helpers that keep files and firewall rules clean.
# https://github.com/febkosq8/utils-scripts
# The scripts in scripts/setup load this file. It does nothing on its own.
# Version: 1.17.1
# shellcheck disable=SC2034,SC2154 # The script and the other shared files set or read these.

# Lines look like [25-Dec-2026 17:05:04 UTC] [LEVEL] [script] message, with [core] for the shared parts. The loader block in
# each script has say_as and utc_time for that. ERROR goes to stderr. DEBUG shows only with --verbose. RUN is a command that
# changes the system, or a file the script writes.
# Everything a run prints is also copied to a state file, for debugging, in ~/.local/state/febkosq8-utils-scripts of the
# person who ran the script. With sudo that is the user who called sudo. The last 10 runs of each script are kept.
# With --no-state-file there is none.
# In a sentence, each part that is filled in has single quotes. The value of a "Label: value" line has none.
state_file=
state_owner=
# 1 while the output is copied to the state file.
state_copying=0
# A script with stages keeps here where it is, such as "stage 1 of 7 (Checks)", for the last line of a run that stops.
state_where=
# What a run that the user stops leaves behind, as a sentence for that line. Empty when there is nothing to say.
state_left=
# A script sets this to 1 before "exit 1" when the user said no to all of it, as that is not a failure.
state_no=
# A function that state_end runs first, for a script that keeps something on the screen, such as a status line.
state_hook=
# The spinner of busy_start in questions.sh, while there is one.
busy_pid=
# The folder of the pipe and the terminal settings from before ask_open in questions.sh, until ask_restore.
ask_dir=
ask_tty=
# The terminal settings from before tick_raw in questions.sh, until tick_restore.
tick_tty=
# The temporary folders of this file and of keys.sh, while there is one. Ctrl-C can come at any moment, so state_end removes them too.
state_tmp=
fetch_dir=
state_t0=$load_t0
verbose=0
# 1 with --no-system-update: then nothing may update or remove a package that is installed already. setup-machine.sh and
# proxmox-container.sh set FEBKOSQ8_NO_SYSTEM_UPDATE for their steps, as most of those do not have the option.
no_system_update=0
[ "${FEBKOSQ8_NO_SYSTEM_UPDATE:-}" != 1 ] || no_system_update=1
# How a person sees an empty value, without quotes around it. Only for printing, never in a command or an option.
none_text='<none>'
# The scripts run on a host and in its containers, so this says which one is meant: this machine ('name').
host_name=$(uname -n | tr -cd 'A-Za-z0-9._-')
this_machine="this machine${host_name:+ ('$host_name')}"
# For what runs on a Proxmox host and not in a container: host 'name', with the short name that its prompt shows.
this_host='this host'
[ -z "$host_name" ] || this_host="host '${host_name%%.*}'"
# The text of this file, for the to-do script that proxmox-container.sh makes. That script has it inside, and then there is no
# load_dir.
common_text=
[ -z "${load_dir:-}" ] || common_text=$(cat "$load_dir/common.sh")

# The colors, all empty when there is no color. That is without a terminal, in a simple one, and with NO_COLOR, see
# https://no-color.org. A script on Proxmox sets FEBKOSQ8_COLOR for the scripts it runs in a container, as they have no
# terminal of their own. The state file never gets the codes: they are taken out on the way there.
color_off='' color_bold='' color_dim='' color_red='' color_green='' color_yellow='' color_blue='' color_magenta='' color_cyan=''
color_bar='' color_pick='' color_strip=''
color_start() {
    if [ "${FEBKOSQ8_COLOR:-}" != 1 ]; then
        [ -t 1 ] && [ -t 2 ] && [ -z "${NO_COLOR:-}" ] || return 0
        case ${TERM:-dumb} in dumb) return 0 ;; esac
    fi
    color_esc=$(printf '\033')
    color_off="${color_esc}[0m" color_bold="${color_esc}[1m" color_dim="${color_esc}[2m" color_red="${color_esc}[31m"
    color_green="${color_esc}[32m" color_yellow="${color_esc}[33m" color_blue="${color_esc}[34m" color_magenta="${color_esc}[35m"
    color_cyan="${color_esc}[36m" color_bar="${color_esc}[1;97;44m" color_pick="${color_esc}[1;97;100m"
    color_strip="s/${color_esc}\\[[0-9;]*m//g"
}
color_start

# The same as in the loader block, with color. Only the time and the level have one.
say_as() {
    case $2 in
        INFO) say_color=$color_blue ;;
        SUCCESS) say_color=$color_green ;;
        WARN) say_color=$color_yellow ;;
        ERROR) say_color=$color_red ;;
        RUN) say_color=$color_cyan ;;
        *) say_color=$color_dim ;;
    esac
    printf '%s[%s]%s %s[%s]%s [%s] %s\n' "$color_dim" "$(utc_time)" "$color_off" "$say_color" "$2" "$color_off" "$1" "$3"
}

# $line_before is the level of the last line on the screen, or empty_line. question_gap in questions.sh reads it. $file_gap is 1 when the
# last line of the state file is empty. The two differ after a question or a debug line. Text that is printed without say empties both.
line_before=
file_gap=
# With a value here, log lines are left out: questions.sh then goes over questions that have their answer already.
say_off=
say() {
    [ -z "$say_off" ] || return 0
    line_before=$1 file_gap=
    say_as "$state_script" "$1" "$2"
}

# Prints an empty line between two parts, on the screen and in the state file, but not where the last line is empty already.
gap() {
    [ -z "$say_off" ] || return 0
    if [ "$line_before" = empty_line ]; then
        [ -n "$file_gap" ] || [ -z "$state_file" ] || { state_flush; state_add ''; }
    elif [ "$state_copying" -eq 1 ]; then
        # Not through the pipe, as a debug line goes to the state file by itself and could overtake it. That keeps each part of the
        # file apart from the next. A closed terminal takes no more text.
        # shortcut: within a part, a debug line can still come before a line that was printed just before it. Waiting in debug
        # too would be slow, so do that only if it makes a log hard to read.
        state_stop
        printf '\n' || :
        [ -n "$file_gap" ] || state_add ''
        state_resume
    else
        printf '\n'
    fi
    line_before=empty_line file_gap=1
}

# The same between the parts of a script that runs alone: the start, the checks, the work and the end. As a step of
# proxmox-container.sh a script stays in one piece, as that script has an empty line between the steps.
part_gap() {
    [ "${FEBKOSQ8_STEP:-}" = 1 ] || gap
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

# A warning for someone who is logged in to this machine, such as to keep the session open. proxmox-container.sh sets FEBKOSQ8_STEP
# for the scripts it runs in a new container, where nobody is logged in. In every other run the warning shows.
warn_alone() {
    if [ "${FEBKOSQ8_STEP:-}" = 1 ]; then debug "Not shown as a warning, as nobody is logged in here: $*"; else warn "$*"; fi
}

# The same for a warning to keep the session open, or to log in again. setup-machine.sh sets FEBKOSQ8_SETUP_STEPS to all steps of its
# run, and says this once after the last one.
warn_session() {
    if [ -n "${FEBKOSQ8_SETUP_STEPS:-}" ]; then debug "Not shown as a warning, as setup-machine.sh says it at the end: $*"; else warn_alone "$*"; fi
}

# A block stands out from the log lines, for a result or for what the user must do. It has no time or level, and no signs at the
# sides, so a command in it can be copied. Usage: block_start COLOR TITLE, then block_command and lines of text, then block_end.
# When the user must run something, the title says so, the command comes first, and then what it does.
block_start() {
    block_color=$color_bold$1 block_title="=== $2 ==="
    gap
    printf '%s%s%s\n' "$block_color" "$block_title" "$color_off"
}

# Usage: block_command COMMAND. Shows a command to copy. It can be several lines.
block_command() {
    printf '\n%s%s%s\n\n' "$color_bold$color_cyan" "$1" "$color_off"
}

block_end() {
    printf '%s%s%s\n' "$block_color" "$(printf '%s\n' "$block_title" | sed 's/./=/g')" "$color_off"
    line_before='' file_gap=''
    gap
}

# Says what the script looked at, found and chose. With --verbose it prints to the normal output, so never call it in $(), in a pipe
# that another command reads, or between busy_start and busy_stop. It always succeeds. Never give it a secret.
debug() {
    [ -z "$say_off" ] || return 0
    if [ "$verbose" -eq 1 ]; then
        say DEBUG "$*"
    elif [ -n "$state_file" ]; then
        state_add "$(say DEBUG "$*")"
    fi
}

# Usage: quoted VALUE. Prints VALUE in single quotes for a debug line, with spaces between its lines, or $none_text when it is empty.
quoted() {
    if [ -n "$1" ]; then printf "'%s'\n" "$(printf '%s\n' "$1" | paste -sd ' ' -)"; else printf '%s\n' "$none_text"; fi
}

# Usage: service_state SERVICE WHEN. Notes if the service starts at boot and if it runs. WHEN is a word such as before or after.
service_state() {
    service_boot=$(systemctl is-enabled "$1" 2>/dev/null) || :
    service_runs=$(systemctl is-active "$1" 2>/dev/null) || :
    debug "Service '$1' $2 this: at boot $(quoted "$service_boot"), now $(quoted "$service_runs")."
}

# Usage: error_as TAG TEXT. Errors go to stderr, which has a pipe of its own, so this waits for the lines before it. Then the error
# goes to the screen and the state file without a pipe, so it also shows when the copy is broken. Never call it in $(), in a pipe or
# with its output sent elsewhere: the wait needs this shell.
error_as() {
    error_text=$(say_as "$1" ERROR "$2")
    error_copying=$state_copying
    state_stop
    printf '%s\n' "$error_text" >&2 || :
    [ -z "$state_file" ] || state_add "$error_text"
    line_before=ERROR file_gap=
    [ "$error_copying" -eq 0 ] || state_resume
}

# For an error that does not end the script.
error() {
    [ -n "$say_off" ] || error_as "$state_script" "$*"
}

fail() {
    say_off=
    [ -z "$busy_pid" ] || busy_stop
    error_as "$state_script" "$*"
    exit 1
}

# The same for a problem in these shared parts.
core_fail() {
    error_as core "$*"
    exit 1
}

# Usage: shell_quote VALUE. Prints VALUE so that a shell reads it back as one word.
shell_quote() {
    case $1 in
        ''|*[!A-Za-z0-9_./:@%+,=-]*) printf '%s\n' "$1" | sed "s/'/'\\\\''/g; 1s/^/'/; \$s/\$/'/" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# Usage: command_text COMMAND ARGS... Prints the command the way you would type it. A value with a line break or another control
# character could fake a log line or change the terminal, so a placeholder takes its place.
command_text() {
    command_line=
    for command_word in "$@"; do
        case $command_word in
            *[[:cntrl:]]*) command_word="'<textWithLineBreaks>'" ;;
            *) command_word=$(shell_quote "$command_word") ;;
        esac
        command_line="$command_line${command_line:+ }$command_word"
    done
    # In UTF-8 there are also control characters of two bytes.
    printf '%s\n' "$command_line" | LC_ALL=C sed "s/$(printf '\302')[$(printf '\200')-$(printf '\237')]/?/g"
}

# Usage: run COMMAND ARGS... Shows a command that changes the system, and then runs it. Its exit code, input and output stay
# the same. The line goes to the normal output, so use show_command for a command whose output goes somewhere else.
# Never give it a secret, such as a password: show a placeholder with "say RUN" instead.
run() {
    say RUN "$(command_text "$@")"
    "$@" || {
        run_rc=$?
        debug "'$1' ended with exit code '$run_rc'."
        return "$run_rc"
    }
}

# Usage: show_command COMMAND ARGS... Only shows it. The command itself comes right after.
show_command() {
    say RUN "$(command_text "$@")"
}

# The same for a command that only reads. It is always in the state file, but on screen only with --verbose.
show_read() {
    debug "Reads with: $(command_text "$@")"
}

# Usage: show_write FILE [USER]. Call it before the script writes FILE itself.
show_write() {
    say RUN "Writing the file '$1'${2:+ as user '$2'}."
}

# What these scripts write to a system starts with this name: the marks around a text in a file, and the comment of every UFW rule.
# fus is short for febkosq8-utils-scripts. Anything without it is made by hand, and is never changed or removed.
fus_mark='fus: '

# Usage: fus_header NAME [COMMENT]. Prints the lines at the top of a file that is all ours. NAME says what the file is, and COMMENT is how
# a comment starts in it, # by default. For a part of a file, fus_start prints the lines above that part, and fus_end the one below it.
# fus_tag prints only the first two lines, for a file that no sync run writes again.
fus_header() {
    fus_tag "$@"
    fus_lost 'to this file' "${2:-#}"
}

fus_start() {
    fus_tag "$1 - start" "${2:-#}"
    fus_lost 'between the start and end line' "${2:-#}"
}

fus_end() {
    printf '%s\n' "${2:-#} $fus_mark$1 - end"
}

fus_tag() {
    printf '%s\n' "${2:-#} $fus_mark$1" "${2:-#} Managed by fus: $repo @ v$version"
}

# Usage: fus_lost WHERE COMMENT.
fus_lost() {
    printf '%s\n' "$2 Manual changes $1 will be lost at the next sync run." "$2 Last sync: $(utc_time)"
}

# Prints what it reads, with the version of this script and the time of now in each header or block that starts with #. Our files on
# GitHub have none of the two yet.
fus_stamp() {
    LC_ALL=C awk -v now="# Last sync: $(utc_time)" -v version=" @ v$version" '
        after && /^# Last sync: / { after = 0; next }
        /^# Managed by fus: / { sub(/ @ v[0-9.]+$/, ""); $0 = $0 version }
        { print; after = 0 }
        /^# Manual changes .* will be lost at the next sync run\.$/ { print now; after = 1 }'
}

# Prints what it reads, without the time of the last sync and the version of the script.
fus_text() {
    LC_ALL=C sed -e '/^# Last sync: /d' -e '/^\/\/ Last sync: /d' -e 's/^\([#/]* Managed by fus: .*\) @ v[0-9.]*$/\1/'
}

# Usage: fus_same OLD NEW. Succeeds when only the time of the last sync or the version differs between two files. Without OLD it fails.
fus_same() {
    [ -f "$1" ] && [ "$(fus_text <"$1")" = "$(fus_text <"$2")" ]
}

# Usage: is_managed FILE. Succeeds when one of these scripts wrote FILE, or a part of it. Earlier versions wrote "Written by" and their name.
is_managed() {
    grep -Eqs "^(#|//) ($fus_mark|Written by [a-z0-9-]+\\.sh)" "$1"
}

# Usage: save_own FILE. Saves a dated copy of a FILE that none of these scripts wrote, before it is replaced or removed.
save_own() {
    if [ ! -f "$1" ]; then
        debug "There is no '$1' yet, so no copy is saved."
    elif is_managed "$1"; then
        debug "'$1' is from an earlier run of this script, so no copy of it is saved."
    else
        own_backup="$1.$(state_stamp).bak"
        run cp -p "$1" "$own_backup" || fail "Could not save '$1' as '$own_backup', so it was not changed."
        warn "Old '$1' saved as '$own_backup'."
    fi
}

# Usage: took START. Prints the time since START (from date +%s), such as 1m 12s.
took() {
    took_s=$(($(date +%s) - $1))
    if [ "$took_s" -ge 60 ]; then printf '%sm %ss' $((took_s / 60)) $((took_s % 60)); else printf '%ss' "$took_s"; fi
}

# Prints a time stamp for file names, such as 25-Dec-2026_17-05-04_UTC.
state_stamp() {
    LC_ALL=C date -u +%d-%b-%Y_%H-%M-%S_UTC
}

# Usage: state_takes_value OPTION. Reads from $usage if a value follows OPTION, as in [--user <userName>] but not in [--verbose].
state_takes_value() {
    case $1 in --*) ;; *) return 1 ;; esac
    case $usage in
        *"$1]"*|*"$1|"*) return 1 ;;
        *"$1 "*) return 0 ;;
    esac
    return 1
}

# Usage: has_control TEXT. Succeeds when TEXT has a line break or another control character, which could change the terminal.
has_control() {
    case $1 in *[[:cntrl:]]*) return 0 ;; esac
    # In UTF-8 there are also control characters of two bytes.
    printf '%s\n' "$1" | LC_ALL=C grep -q "$(printf '\302')[$(printf '\200')-$(printf '\237')]"
}

# Ends this shell with the usual exit code when the terminal closes, with Ctrl-C, with Ctrl-\ and with a TERM signal. state_end
# knows these codes. A subshell needs its own call.
trap_signals() {
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 131' QUIT
    trap 'exit 143' TERM
}

# Prints the rows and the columns of the terminal. Never use "stty size" for this: the stty of Ubuntu 26.04 also writes back the settings
# it has just read, and a status line or a spinner would then undo what a question sets at the same time. With -a it only reads.
tty_size() (
    tty_text=$(LC_ALL=C stty -a </dev/tty) || exit 1
    case $tty_text in
        *'rows '*'columns '*) tty_rows=${tty_text#*rows } tty_cols=${tty_text#*columns } ;;
        # BSD and macOS have the number first.
        *' rows; '*' columns;'*) tty_rows=${tty_text%% rows;*} tty_cols=${tty_text%% columns;*}; tty_rows=${tty_rows##* } tty_cols=${tty_cols##* } ;;
        *) exit 1 ;;
    esac
    printf '%s %s\n' "${tty_rows%%;*}" "${tty_cols%%;*}"
) 2>/dev/null

# Prints the name of this system, such as Ubuntu 24.04.3 LTS, or nothing.
system_name_here() {
    sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null | tr -d '"'
}

# Prints the top of the screen, only on a terminal: the name and version of this script, the machine, and a thin line of at most 79 columns.
header_show() {
    [ -t 1 ] || return 0
    header_width=$(tty_size) || header_width=80
    header_width=${header_width#* }
    # Some terminals, such as serial ones, report a size of 0.
    if [ "$header_width" -lt 20 ] || [ "$header_width" -gt 80 ]; then header_width=80; fi
    header_width=$((header_width - 1))
    header_system=$(system_name_here)
    header_user=$(id -un)
    case ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} in *[Uu][Tt][Ff]*) header_dash='─' ;; *) header_dash=- ;; esac
    printf '\n%s%.*s%s\n' "$color_bold" "$header_width" "$title $version" "$color_off"
    printf '%s%.*s%s\n' "$color_dim" "$header_width" \
        "Host '${host_name:-$none_text}'  /  ${header_system:-$none_text}  /  User '$header_user'" "$color_off"
    printf '%s%s%s\n' "$color_dim" "$(printf '%*s' "$header_width" '' | sed "s/ /$header_dash/g")" "$color_off"
}

# Usage: state_start "$@". Answers --help, reads --state-dir and --no-state-file, starts the state file and prints the title.
state_start() {
    state_given_dir=
    state_off=0
    state_prev=
    for state_arg in "$@"; do
        if [ "$state_prev" = --state-dir ]; then
            state_given_dir=$state_arg
            case $state_arg in ''|-*) core_fail "--state-dir needs a folder." ;; esac
            ! has_control "$state_arg" || core_fail "--state-dir needs a folder without line breaks or other control characters."
        elif [ "$state_arg" = --no-state-file ] && ! state_takes_value "$state_prev"; then
            state_off=1
        elif [ "$state_arg" = -h ] || [ "$state_arg" = --help ]; then
            state_info
            printf '\nUsage: %s\n' "$usage"
            exit 0
        fi
        state_prev=$state_arg
    done
    [ "$state_prev" != --state-dir ] || core_fail "--state-dir needs a folder."
    [ "$state_off" -eq 0 ] || [ -z "$state_given_dir" ] || core_fail "--no-state-file and --state-dir cannot be used together. Choose one."
    # Before the state file starts, so it is only on the screen.
    header_show
    [ "$state_off" -eq 1 ] || state_open "$@"
    # Also without a state file, as state_end prints the run time.
    trap state_end 0
    trap_signals
    state_info
    printf '%-10s : %s\n' 'State file' "${state_file:-$none_text}"
    if [ "$state_off" -eq 1 ]; then
        say_as core INFO "This run is not saved to a local state file."
    elif [ -z "$state_file" ]; then
        say_as core WARN "This run is not saved to a local state file, as it could not be made."
    fi
    state_flush
    [ -z "$state_file" ] || debug "State folder '$state_dir' comes from $state_from."
    # No option takes a control character. A text with line breaks can be a private key, so it stops here, before an error can
    # repeat it.
    ! has_control "$*" || core_fail "An option has a line break or another control character in it. Use plain text only."
    case $* in
        *tskey-*) core_fail "An option has a Tailscale key in it. No script takes one, as you sign in with a link." ;;
    esac
    part_gap
}

# Prints the name, title, description, version and repository of this script.
state_info() {
    printf '%-10s : %s\n' Script "$state_script.sh" Title "$title" Desc "$desc" Version "$version" Repo "$repo"
}

# Usage: state_as COMMAND... Runs a command that writes in the state folder. If that folder is in the hands of a user, as with
# sudo, it runs as $state_owner, never as root, because a link planted in a folder that a user controls could send what root writes to any file.
# setpriv is in util-linux. It turns into the command instead of waiting for it, so Ctrl-C cannot stop the copy early.
state_as() {
    if [ -n "$state_owner" ]; then
        setpriv --reuid "$state_uid" --regid "$state_gid" --init-groups -- "$@"
    else
        "$@"
    fi
}

# Usage: state_add TEXT. Adds lines to the state file only.
state_add() {
    state_text=$1 file_gap=
    [ -z "$color_strip" ] || state_text=$(printf '%s\n' "$1" | LC_ALL=C sed "$color_strip")
    if [ -n "$state_owner" ]; then
        printf '%s\n' "$state_text" | state_as tee -a "$state_file" >/dev/null || :
    else
        # A full disk must not stop the script.
        printf '%s\n' "$state_text" >>"$state_file" || :
    fi
}

# Prints the state folder of root itself. pct exec can leave HOME empty, so this does not use it.
state_root_dir() {
    state_root=$(getent passwd root | cut -d: -f6)
    printf '%s/.local/state/febkosq8-utils-scripts\n' "${state_root:-/root}"
}

# Finds the user who called sudo, and sets $state_owner and $state_dir. Returns 1 when there is none, or when it is root.
state_sudo_user() {
    [ -n "${SUDO_USER:-}" ] || return 1
    IFS=: read -r state_name _ state_uid state_gid _ state_home _ <<EOF
$(getent passwd "$SUDO_USER")
EOF
    [ "$state_name" = "$SUDO_USER" ] && [ "$state_uid" -ne 0 ] && [ -d "$state_home" ] || return 1
    state_owner=$state_name
    state_dir=$state_home/.local/state/febkosq8-utils-scripts
}

# Looks for a user who can swap $state_dir, or a folder above it, for a link, and sets $state_owner to that user. It looks at
# the path as given and at the real one. Returns 1, with the reason in $state_why, when root cannot write there safely.
state_dir_owner() {
    state_there=$state_dir
    while [ ! -e "$state_there" ] && [ ! -L "$state_there" ]; do state_there=$(dirname "$state_there"); done
    state_real=$(cd -P -- "$state_there" 2>/dev/null && pwd -P) || state_real=
    for state_part in "$state_there" "${state_real:-/}"; do
        while :; do
            read -r state_mode _ state_part_uid _ <<EOF
$(ls -nd "$state_part")
EOF
            if [ "$state_part_uid" != 0 ]; then
                if [ -z "$state_owner" ]; then
                    IFS=: read -r state_owner _ state_uid state_gid _ <<EOF
$(getent passwd "$state_part_uid")
EOF
                    state_part_owner=$state_part_uid
                fi
                [ -n "$state_owner" ] || { state_why="'$state_part' belongs to user ID '$state_part_uid', which has no name here."; return 1; }
                [ "$state_part_owner" = "$state_part_uid" ] || { state_why="More than one user can change '$state_dir' or a folder above it."; return 1; }
            else
                # In a folder with the sticky bit, such as /tmp, users can only swap what is theirs. The mode of a link means nothing.
                case $state_mode in
                    l*|?????????[tT]*) ;;
                    ?????w*|????????w*) state_why="Other users can change '$state_part'."; return 1 ;;
                esac
            fi
            [ "$state_part" != / ] || break
            state_part=$(dirname "$state_part")
        done
    done
}

# Creates an empty state file, $state_new, in $state_dir. If the name is taken, it tries the next second.
state_create() {
    # The umask makes a new folder 0700 and the file 0600. A folder that is already there keeps its mode.
    (umask 077 && state_as mkdir -p "$state_dir") || return 1
    while :; do
        state_new=$state_dir/$(state_stamp)-$state_script.log
        # set -C refuses a file that is already there, but still opens pipes and devices, so check for those too.
        if [ ! -e "$state_new" ] && [ ! -L "$state_new" ]; then
            state_made=0
            # Exit code 3 is for a file that was made, but is not a plain file of this user.
            # shellcheck disable=SC2016 # The inner shell expands these.
            (umask 077 && state_as sh -c 'set -C; true >"$1" || exit 1; [ -f "$1" ] && [ ! -L "$1" ] && [ -O "$1" ] || exit 3' sh "$state_new") 2>/dev/null || state_made=$?
            case $state_made in 0) return 0 ;; 3) return 1 ;; esac
        fi
        [ -e "$state_new" ] || [ -L "$state_new" ] || return 1
        sleep 1
    done
}

# Starts the state file and copies everything the script prints into it.
state_open() {
    state_from="the home folder of user '$(id -un)'"
    if [ -n "$state_given_dir" ]; then
        state_from=--state-dir
        case $state_given_dir in /*) ;; *) state_given_dir=$PWD/$state_given_dir ;; esac
        state_dir=$state_given_dir
        if [ "$(id -u)" -eq 0 ]; then
            # Again once the folder is there, as someone could have been faster. After that, only the real path counts.
            state_dir_owner && { (umask 077 && state_as mkdir -p "$state_dir") 2>/dev/null || :; } && state_dir_owner ||
                core_fail "Root does not write state files to '$state_dir'. $state_why Choose another folder with --state-dir <pathToStateFolder>."
            [ ! -d "$state_dir" ] || state_dir=${state_real:-$state_dir}
        fi
    elif [ "$(id -u)" -eq 0 ]; then
        if state_sudo_user; then state_from="user '$state_owner', who called sudo"; else state_dir=$(state_root_dir); fi
    else
        [ -z "${XDG_STATE_HOME:-}" ] || state_from=XDG_STATE_HOME
        state_dir=${XDG_STATE_HOME:-$HOME/.local/state}/febkosq8-utils-scripts
    fi
    if ! state_create; then
        [ -z "$state_given_dir" ] || core_fail "Cannot write state files to '$state_dir'. Choose another folder with --state-dir <pathToStateFolder>."
        return 0
    fi
    state_tmp=$(mktemp -d) && mkfifo "$state_tmp/out" "$state_tmp/err" || return 0
    state_file=$state_new
    # A text with a line break can be a private key that was pasted into the wrong option.
    state_args=
    for state_arg in "$@"; do
        ! has_control "$state_arg" || state_arg='[has a control character]'
        state_args="$state_args${state_args:+ }$state_arg"
    done
    state_os=$(system_name_here)
    state_add "$(printf '%s\n%s.sh %s\n%s\nShared files: %s\nArgs: %s\nHost: %s\nOS: %s\nUser: %s\nStart: %s' "$title" "$state_script" "$version" "$repo" "$shared_files" "${state_args:-$none_text}" \
        "$(uname -n)" "${state_os:-$none_text}" "$(id -un)" "$(utc_time)")

${load_lines%?}"
    # Newest first by file time, as the names do not sort by date. Before version 1.17.0 the time was behind the name of the script.
    state_time='[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4}_[0-9]{2}-[0-9]{2}-[0-9]{2}_UTC'
    # In a shared folder the old files can belong to another user. That must not stop the script.
    # shellcheck disable=SC2010,SC2012 # The names are this script's own, with no odd characters.
    ls -t "$state_dir" | grep -Ex "($state_time-$state_script|$state_script-$state_time)\.log" | tail -n +11 |
        while IFS= read -r state_old; do state_as rm -f "$state_dir/$state_old" 2>/dev/null </dev/null || :; done
    state_copy
}

# Copies what it reads to the screen and to the state file. With color, tee still writes to the screen at once, and only the
# copy for the file goes through sed, line by line. When sed cannot write, such as on a full disk, cat keeps tee going.
state_tee() {
    if [ -z "$color_strip" ]; then
        state_as tee -a "$state_file"
    else
        # shellcheck disable=SC2016 # The inner shell expands these.
        { tee /dev/fd/5 5>&1 >&6 | state_as sh -c 'LC_ALL=C sed -u "$2" >>"$1" || exec cat >/dev/null' sh "$state_file" "$color_strip"; } 6>&1
    fi
}

# Copies all output from now on to the state file, through the two pipes in $state_tmp.
state_copy() {
    # Two copies, so errors still reach the screen on stderr.
    (trap '' HUP INT QUIT TERM && state_tee) <"$state_tmp/out" &
    state_tee_out=$!
    (trap '' HUP INT QUIT TERM && state_tee >&2) <"$state_tmp/err" &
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
    state_resume
}

# Copies again after state_stop.
state_resume() {
    if state_tmp=$(mktemp -d) && mkfifo "$state_tmp/out" "$state_tmp/err"; then
        state_copy
    else
        say_as core WARN "Cannot make a temporary folder. The rest of the output is not in the state file."
    fi
}

# Usage: in_background. Succeeds when another program has the terminal, so that reading from it or changing it stops this script. Sets
# $group_leader to the process that leads the group of this script. Without /proc, as on macOS, it never succeeds.
in_background() {
    { read -r process_line </proc/$$/stat; } 2>/dev/null || return 1
    # Behind the name in brackets: state, parent, group, session, terminal, and the group that has the terminal.
    # shellcheck disable=SC2086 # One word for each.
    set -- ${process_line##*) }
    group_leader=$3
    [ "$5" -ne 0 ] && [ "$3" -ne "$6" ]
}

# Makes sure that this script can use the terminal. Returns 1 when it cannot. Call it before stty, or before anything reads from the
# terminal. In "curl | sudo sh", sudo starts the script in the background, and gives it the terminal once it stops for that. The sudo of
# Ubuntu 26.04 (sudo-rs before the fix of https://github.com/trifectatechfoundation/sudo-rs/issues/1527) then only wakes the script itself.
# A stty or tee that stopped with it sleeps forever. So only the script itself stops here, before any stty.
take_terminal() {
    in_background || return 0
    # Only for the leader of the group is there a sudo, or a shell of the user, that sees the stop.
    [ "$group_leader" -ne $$ ] || kill -TTOU $$
    ! in_background
}

# Usage: on_terminal COMMAND... Runs a command that the user works with, and returns its exit code. It gets the terminal itself, so
# what it prints and what the user types is not in the state file. Call it only when there is a terminal, and never in $() or a pipe.
on_terminal() {
    # A run with --defaults asks nothing, so it can stay in the background.
    [ "${defaults:-0}" -ne 0 ] || take_terminal || :
    on_copying=$state_copying
    state_stop
    line_before='' file_gap=''
    on_code=0
    "$@" </dev/tty >/dev/tty 2>&1 || on_code=$?
    [ "$on_copying" -eq 0 ] || state_resume
    return "$on_code"
}

# Usage: state_end [EXIT_CODE]. Runs on exit: prints the run time and closes the state file.
state_end() {
    state_rc=${1:-$?}
    say_off=
    [ -z "$busy_pid" ] || busy_stop
    [ -z "$ask_dir" ] || ask_restore
    [ -z "$tick_tty" ] || tick_restore
    [ -z "$state_tmp" ] || rm -rf "$state_tmp"
    [ -z "$fetch_dir" ] || rm -rf "$fetch_dir"
    [ -z "$state_hook" ] || "$state_hook"
    # A closed terminal takes no more text. The rest must still run.
    part_gap || :
    state_stopped="after '$(took "$state_t0")'${state_where:+, in $state_where}.${state_left:+ $state_left}"
    case $state_rc${state_no:+no} in
        0*) state_line=$(say_as core SUCCESS "Finished in '$(took "$state_t0")'.") ;;
        1no) state_line=$(say_as core WARN "You stopped this $state_stopped") ;;
        129) state_line=$(say_as core WARN "A closed terminal stopped this $state_stopped") ;;
        130) state_line=$(say_as core WARN "You stopped this with Ctrl-C $state_stopped") ;;
        131) state_line=$(say_as core WARN "You stopped this with Ctrl-\\ $state_stopped") ;;
        143) state_line=$(say_as core WARN "A TERM signal stopped this $state_stopped") ;;
        *) state_line=$(say_as core ERROR "Failed after '$(took "$state_t0")', exit code '$state_rc'${state_where:+, in $state_where}.") ;;
    esac
    if [ -n "$state_file" ]; then
        state_stop
        # A closed terminal takes no more text, but the state file still gets its last lines.
        state_path=$(say_as core INFO "State file: $state_file")
        printf '%s\n' "$state_path" || :
        state_add "$(printf '%s\n%s\n\nExit code: %s\nEnd: %s\nRun time: %s' "$state_path" "$state_line" "$state_rc" \
            "$(utc_time)" "$(took "$state_t0")")"
    fi
    if [ "$state_rc" -eq 0 ]; then printf '%s\n' "$state_line"; else printf '%s\n' "$state_line" >&2 || :; fi
}

# The checks of the machine, before the first question or change. A script calls machine_start, then for each check
# machine_check and one of machine_passed and machine_failed, or a function below that does so. Then comes machine_end, which
# stops the script when a check failed. $machine_ok is 1 when the last check passed, for a check that needs it.
# Without root, tools such as sshd can look missing, so those checks come after a passed machine_root.
machine_start() {
    machine_count=0 machine_bad=0 machine_ok=1
    log "Checking $this_machine."
}

# Usage: machine_check QUESTION. Call it before the work of the check, so the log shows a check that hangs.
machine_check() {
    machine_count=$((machine_count + 1))
    machine_t0=$(date +%s)
    debug "Check '$machine_count' starts: $1."
}

machine_passed() {
    machine_ok=1
    success "Check passed: $*"
    debug "Check '$machine_count' finished in '$(took "$machine_t0")'."
}

machine_failed() {
    machine_bad=$((machine_bad + 1)) machine_ok=0
    error "Check failed: $*"
    debug "Check '$machine_count' finished in '$(took "$machine_t0")'."
}

machine_end() {
    machine_s=s
    [ "$machine_count" -gt 1 ] || machine_s=
    [ "$machine_bad" -eq 0 ] || fail "'$machine_bad' of '$machine_count' check$machine_s failed. Nothing was changed."
    if [ "$machine_count" -gt 1 ]; then success "All '$machine_count' checks passed."; else success "The only check passed."; fi
    part_gap
}

# Usage: machine_root [HOW].
machine_root() {
    machine_check "is this running as root"
    if [ "$(id -u)" -eq 0 ]; then
        machine_passed "running as root."
    else
        machine_failed "not running as root. Run this script as root ${1:-(use sudo)}."
    fi
}

# Usage: machine_no_sudo REASON.
machine_no_sudo() {
    machine_check "is this running without sudo"
    if [ -z "${SUDO_USER:-}" ]; then
        machine_passed "running without sudo."
    else
        machine_failed "running with sudo. Run this script without sudo, so it $1."
    fi
}

machine_sshd() {
    machine_check "is OpenSSH server installed"
    if command -v sshd >/dev/null 2>&1; then
        machine_passed "OpenSSH server is installed."
    else
        machine_failed "OpenSSH server is not installed."
    fi
}

# Usage: machine_packages PROBLEM COMMAND... Looks for the first package manager of COMMAND, such as apt-get.
machine_packages() {
    machine_check "is there a package manager this script supports"
    machine_packages_find "$@"
}

machine_packages_find() {
    machine_problem=$1
    shift
    debug "Package managers looked for, first one wins: '$*'."
    for machine_tool in "$@"; do
        command -v "$machine_tool" >/dev/null 2>&1 || continue
        machine_passed "package manager is '${machine_tool%-get}'."
        return 0
    done
    machine_failed "$machine_problem"
}

# Usage: machine_installs COMMAND NAME. For a tool that the script installs when it is missing.
machine_installs() {
    machine_check "is '$2' installed, or a package manager that can install it"
    if command -v "$1" >/dev/null 2>&1; then
        machine_passed "'$2' is installed."
    else
        machine_packages_find "'$2' is not installed. This script can install it with apt, dnf or pacman, but none of them was found." apt-get dnf pacman
    fi
}

# Usage: enable_epel [optional]. Adds EPEL, the extra package source of the Fedora project, on RHEL-like systems. They need it for
# packages such as UFW. It does nothing on Fedora, which has these packages itself, and on systems without dnf. When it cannot be added,
# the script stops, or with optional only warns.
enable_epel() {
    command -v dnf >/dev/null 2>&1 || { debug "EPEL is not needed, as this system has no dnf."; return 0; }
    ! grep -Eq '^ID="?fedora"?$' /etc/os-release || { debug "EPEL is not needed, as Fedora has these packages itself."; return 0; }
    show_read dnf -q repolist
    ! dnf -q repolist </dev/null | grep -qi epel || { debug "EPEL is a package source of this system already."; return 0; }
    log "Adding EPEL, the extra package source of the Fedora project."
    epel_major=$(sed -n 's/^VERSION_ID="\{0,1\}\([0-9]*\).*/\1/p' /etc/os-release)
    # RHEL itself has no epel-release package, so that one comes from the Fedora project.
    install_packages epel-release ||
        install_packages "https://dl.fedoraproject.org/pub/epel/epel-release-latest-$epel_major.noarch.rpm" ||
        case ${1:-} in
            optional) warn "Could not add EPEL. Going on without it." ;;
            *) fail "Could not add EPEL. Add it by hand first: https://docs.fedoraproject.org/en-US/epel/" ;;
        esac
}

# Runs a command that needs root, with sudo when this script does not run as root.
run_as_root() {
    if [ "$(id -u)" -eq 0 ]; then run "$@"; else run sudo "$@"; fi
}

# Updates the package list of apt. dnf does that by itself, and pacman must not do it without updating the whole system.
# DPkg::Lock::Timeout does not cover the lock of the list, so this tries again while another program holds it, such as the daily
# timer. Any other error of apt is the exit code of this function.
update_packages() {
    command -v apt-get >/dev/null 2>&1 || { debug "No package list to update, as this system has no apt."; return 0; }
    # In English, as the text of the error tells what went wrong.
    set -- env DEBIAN_FRONTEND=noninteractive LC_ALL=C apt-get update
    [ "$(id -u)" -eq 0 ] || set -- sudo "$@"
    show_command "$@"
    update_try=1
    while :; do
        update_rc=0
        # Only the errors go into update_error. The rest goes to the screen right away, through 7.
        { update_error=$("$@" 2>&1 >&7 7>&- </dev/null) || update_rc=$?; } 7>&1
        case $update_rc:$update_error in
            0:*) break ;;
            *'Could not get lock'*) ;;
            *) debug "apt-get update ended with exit code '$update_rc'."; break ;;
        esac
        debug "Try '$update_try' of '6': $(quoted "$update_error")"
        [ "$update_try" -lt 6 ] || fail "Another program still uses apt after '6' tries. Wait until it is done, then run this script again."
        [ "$update_try" -gt 1 ] || log "Another program uses apt now. Waiting for it, for up to '100' seconds."
        update_try=$((update_try + 1))
        sleep 20
    done
    [ -z "$update_error" ] || printf '%s\n' "$update_error" >&2
    return "$update_rc"
}

# Usage: has_package PACKAGE. Succeeds when it is installed.
has_package() {
    if command -v apt-get >/dev/null 2>&1; then
        # The second letter is the state, and i is installed. Settings alone have a c there.
        # shellcheck disable=SC2016 # dpkg-query fills this in.
        case $(dpkg-query -W -f '${db:Status-Abbrev}' "$1" 2>/dev/null) in ?i*) return 0 ;; *) return 1 ;; esac
    elif command -v dnf >/dev/null 2>&1; then
        rpm -q "$1" >/dev/null 2>&1
    else
        pacman -Q "$1" >/dev/null 2>&1
    fi
}

# Usage: new_packages PACKAGE... For --no-system-update. Sets $packages_new to those of them that are not installed yet. Returns 1, with
# a warning, when they cannot be installed without an update or a removal of another package.
new_packages() {
    packages_new=
    for package_name in "$@"; do
        has_package "$package_name" || packages_new="$packages_new${packages_new:+ }$package_name"
    done
    [ -n "$packages_new" ] || { log "Installed already, and not updated because of --no-system-update: '$*'."; return 0; }
    # The names are plain words, so splitting them is safe.
    # shellcheck disable=SC2086
    set -- $packages_new
    # The package manager says what it would do, without doing it. When it only has an error, the real install shows that.
    if command -v apt-get >/dev/null 2>&1; then
        show_read apt-get -s install "$@"
        packages_hit=$(LC_ALL=C apt-get -s install "$@" 2>/dev/null </dev/null |
            awk '$1 == "Remv" || ($1 == "Inst" && $3 ~ /^\[/) { print $2 }' | paste -sd ' ' -)
    elif command -v dnf >/dev/null 2>&1; then
        set -- env LC_ALL=C dnf install --assumeno "$@"
        [ "$(id -u)" -eq 0 ] || set -- sudo "$@"
        show_read "$@"
        # A package can also replace another one. The line for that is below the new package.
        packages_hit=$("$@" 2>/dev/null </dev/null | awk '
            /^Transaction/ || /^=/ { changes = 0 }
            /^[A-Z].*:$/ { changes = /^(Upgrading|Downgrading|Reinstalling|Removing)/; next }
            $1 == "replacing" { print $2; next }
            changes && /^ / { print $1 }' | sort -u | paste -sd ' ' -)
    else
        warn "Not installed: '$packages_new'. Arch supports a new package only together with a full update, and --no-system-update is on."
        return 1
    fi
    [ -n "$packages_hit" ] || return 0
    warn "Not installed: '$packages_new'. That would update or remove '$packages_hit', and --no-system-update is on."
    return 1
}

# Usage: install_packages PACKAGE... With apt and dnf, one that is installed already can get updated by this, but not with
# --no-system-update.
install_packages() {
    ! command -v apt-get >/dev/null 2>&1 || update_packages || return
    if [ "$no_system_update" -eq 1 ]; then
        new_packages "$@" || return
        # shellcheck disable=SC2086 # As above.
        set -- $packages_new
        [ $# -gt 0 ] || return 0
    fi
    if command -v apt-get >/dev/null 2>&1; then
        debug "Package manager: apt."
        run_as_root env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y "$@" </dev/null
    elif command -v dnf >/dev/null 2>&1; then
        debug "Package manager: dnf."
        run_as_root dnf install -y "$@" </dev/null
    elif command -v pacman >/dev/null 2>&1; then
        debug "Package manager: pacman."
        run_as_root pacman -S --needed --noconfirm "$@" </dev/null
    else
        fail "This script supports apt, dnf and pacman. Install this by hand: $*"
    fi
}

# Usage: stop_service SERVICE. Stops it and keeps it from starting at boot, when this system has it.
stop_service() {
    if systemctl cat "$1" >/dev/null 2>&1; then
        run systemctl disable --now "$1" || warn "Could not stop the service '$1'."
    else
        debug "There is no service '$1' to stop."
    fi
}

# Usage: remove_packages PACKAGE... Removes those of them that are installed. Their data stays, and with apt their settings too.
remove_packages() {
    packages_here=
    for package_name in "$@"; do
        has_package "$package_name" || continue
        packages_here="$packages_here${packages_here:+ }$package_name"
    done
    debug "Installed, of '$*': $(quoted "$packages_here")."
    [ -n "$packages_here" ] || return 0
    # The names are plain words, so splitting them is safe.
    # shellcheck disable=SC2086
    set -- $packages_here
    if command -v apt-get >/dev/null 2>&1; then
        run_as_root env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 remove -y "$@" </dev/null
    elif command -v dnf >/dev/null 2>&1; then
        # By default dnf also removes what came along with them, such as a firewall that is in use by now.
        run_as_root dnf --setopt=clean_requirements_on_remove=False remove -y "$@" </dev/null
    else
        run_as_root pacman -R --noconfirm "$@" </dev/null
    fi || fail "Could not remove these packages: $packages_here"
}

# Usage: check_gone COMMAND NAME. Stops the script when COMMAND is still there after its packages were removed, such as one from snap.
check_gone() {
    # The shell remembers where a command was.
    hash -r
    ! command -v "$1" >/dev/null 2>&1 ||
        fail "'$2' is still here, as '$(command -v "$1")'. It did not come from a package that this script knows, so remove it by hand."
    success "'$2' is not installed anymore."
}

# Usage: delete_data_folder FOLDER [USER]. Deletes the data of a program, when it is there. A folder of the user can be mounted in there, and
# that must stay, so then all of it stays. With USER, that user deletes it, as root never deletes in the home folder of another user.
delete_data_folder() {
    if [ -L "$1" ] || grep -qsF -e " $1 " -e " $1/" /proc/self/mounts; then
        warn "'$1' stays, as it is a link or has something mounted in it. Look at it, and delete it yourself."
    elif [ -e "$1" ]; then
        run ${2:+runuser -u "$2" --} rm -rf "$1" || warn "Could not delete all of '$1'."
    else
        debug "There is no '$1' to delete."
    fi
}

# Usage: user_write USER FILE MODE. Puts what it reads in place of FILE, in the home folder of USER. It runs as USER, never as
# root, so a link planted there leads nowhere the user cannot write. The old FILE stays until the new one is complete.
user_write() {
    show_write "$2" "$1"
    # shellcheck disable=SC2016 # The user's shell expands these.
    runuser -u "$1" -- sh -c 'umask 077
new=
trap "[ -z \"\$new\" ] || rm -f \"\$new\"" 0
trap "exit 1" HUP INT QUIT TERM
[ ! -d "$1" ] && new=$(mktemp "$1.XXXXXX") || exit 1
cat >"$new" && chmod "$2" "$new" && mv -f "$new" "$1" || exit 1' sh "$2" "$3"
}

# Prints the block that loads nvm and pnpm in a new shell. node.sh adds it, and shell-profile.sh when an older block had those lines.
node_block() {
    fus_start 'node settings'
    cat <<'EOF'
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
[ -s "$NVM_DIR/bash_completion" ] && . "$NVM_DIR/bash_completion"
export PNPM_HOME="$HOME/.local/share/pnpm"
case ":$PATH:" in
  *":$PNPM_HOME/bin:"*) ;;
  *) export PATH="$PNPM_HOME/bin:$PATH" ;;
esac
EOF
    fus_end 'node settings'
}

# Usage: block_marks NAME. Prints the start line of the block NAME, and the one that earlier versions wrote, for grep -F.
block_marks() {
    printf '%s\n' "# $fus_mark$1 settings - start" "# <--Febkosq8 $1 - start-->"
}

# The files that block_save saved a copy of in this run, one per line.
block_saved=

# Usage: block_save FILE. Saves a dated copy of FILE next to it, once per run. Its name is then in $block_backup.
block_save() {
    ! printf '%s\n' "$block_saved" | grep -Fxq -e "$1" || return 0
    block_backup="$1.$(state_stamp).bak"
    run cp -p "$1" "$block_backup" || fail "Could not save '$1' as '$block_backup', so it was not changed."
    log "Old '$1' saved as '$block_backup'."
    block_saved="$block_saved
$1"
}

# Usage: block_read FILE NAME. Puts the text of FILE in $work_dir/marked, with the marks of now around the block NAME. These are then also
# in $begin and $end. Stops the script when they do not match up, as removing the old block could then remove your own settings.
block_read() {
    begin="# $fus_mark$2 settings - start"
    end="# $fus_mark$2 settings - end"
    # Earlier versions had other marks. From here on, a block with those is the same as one with the new marks.
    awk -v begin="$begin" -v end="$end" -v old="# <--Febkosq8 $2 - " '
        $0 == old "start-->" { $0 = begin }
        $0 == old "end-->" { $0 = end }
        { print }
    ' "$1" > "$work_dir/marked"
    awk -v begin="$begin" -v end="$end" '
        $0 == begin { if (inside) exit bad = 1; inside = 1 }
        $0 == end { if (!inside) exit bad = 1; inside = 0 }
        END { exit bad || inside }
    ' "$work_dir/marked" || fail "The start and end lines of the '$2' block in '$1' do not match up. Fix them by hand first."
}

# Usage: block_write FILE. Puts the text of $work_dir/new in FILE. Its owner, permissions and any link stay the same.
block_write() {
    show_write "$1"
    cat "$work_dir/new" > "$1"
    success "Updated '$1'."
}

# Usage: remove_block FILE NAME. Takes the marked block, and the empty line that update_block put above it, out of FILE. FILE is saved first.
remove_block() {
    if ! grep -Fxqs -e "$(block_marks "$2")" "$1"; then
        debug "'$1' has no '$2' block."
        return 0
    fi
    block_read "$1" "$2"
    awk -v begin="$begin" -v end="$end" '
        $0 == begin { inside = 1; empty = 0 }
        !inside && empty { print ""; empty = 0 }
        !inside && $0 == "" { empty = 1; next }
        !inside { print }
        $0 == end { inside = 0 }
        END { if (empty) print "" }
    ' "$work_dir/marked" > "$work_dir/new"
    block_save "$1"
    block_write "$1"
}

# Usage: update_block FILE SETTINGS NAME. Replaces the marked block in FILE, or adds it at the end. When it replaces other text, FILE is
# saved first, once per run, as someone could have changed the block by hand. The name of that copy is then in $block_backup.
# The marks are the ones of fus_start and fus_end, with "NAME settings".
update_block() {
    [ "$(head -n 1 "$2")" = "# $fus_mark$3 settings - start" ] && [ "$(tail -n 1 "$2")" = "# $fus_mark$3 settings - end" ] ||
        fail "The settings for '$3' are incomplete."
    [ -e "$1" ] || debug "'$1' does not exist yet, so it is made."
    touch "$1"
    block_read "$1" "$3"

    # The block stays where it is, so running this again changes nothing else in the file.
    awk -v begin="$begin" -v end="$end" -v block="$2" '
        function add() { while ((getline line < block) > 0) print line; close(block); added = 1 }
        $0 == begin { inside = 1; if (!added) add() }
        !inside { print; last = $0 }
        $0 == end { inside = 0 }
        END { if (!added) { if (last != "") print ""; add() } }
    ' "$work_dir/marked" > "$work_dir/new"
    if fus_same "$1" "$work_dir/new"; then
        debug "The '$3' block in '$1' is right already, so only its version and the time of the last sync change."
    elif grep -Fxq -e "$begin" "$work_dir/marked"; then
        debug "The '$3' block in '$1' is replaced, in the same place."
        block_save "$1"
    else
        debug "'$1' has no '$3' block yet, so it goes at the end."
    fi
    block_write "$1"
}

# Usage: ufw_rows [PORT...]. Reads the output of "ufw show added", and prints a row with tabs for each rule:
#   1 the rule without its note, with limit as allow and without log, as those open the same
#   2 the rule as UFW shows it, without its note
#   3 the interface of an incoming rule that allows something, or -
#   4 if that rule opens one of PORT over TCP: all for every address, some for only a few, or -
#     closed for a deny or reject rule for one of PORT that counts everywhere
#   5 the note
# A rule that names no port, such as "allow in on tailscale0", counts as opening none.
ufw_rows() {
    awk -v wanted="$*" -v OFS='\t' '
        !sub(/^ufw /, "") { next }
        {
            note = ""
            at = index($0, " comment \047")
            if (at) { note = substr($0, at + 10); $0 = substr($0, 1, at - 1) }
            shown = $0
            sub(/^limit /, "allow ")
            sub(/^route limit /, "route allow ")
            sub(/ log(-all)? /, " ")
            sub(/ log(-all)?$/, "")
            interface = opens = "-"
            if ($1 ~ /^(allow|deny|reject)$/ && $2 != "out") {
                addresses = "all"
                # The short form is "allow 22/tcp", and the long one "allow in on eth0 from 192.0.2.0/24 to any port 22 proto tcp".
                split(NF == 2 ? $2 : "", short, "/")
                list = short[1]
                protocol = short[2]
                for (i = 2; i < NF; i++) {
                    if ($i == "on") interface = $(i + 1)
                    if ($i == "proto") protocol = $(i + 1)
                    if ($i == "from" || ($i == "to" && $(i + 1) != "any")) addresses = "some"
                    if ($i == "to" && ($(i + 2) == "port" || $(i + 2) == "app")) list = $(i + 3)
                }
                if (list == "OpenSSH" || list == "SSH") list = 22
                # It can be a list with ranges, such as 22,8000:8010.
                count = protocol == "udp" ? 0 : split(list, parts, ",")
                ports_count = split(wanted, ports, " ")
                for (i = 1; i <= count; i++) {
                    ends = split(parts[i], range, ":")
                    for (j = 1; j <= ports_count; j++)
                        if (ports[j] + 0 >= range[1] + 0 && ports[j] + 0 <= range[ends] + 0) opens = addresses
                }
                if ($1 != "allow") {
                    opens = opens == "all" && interface == "-" ? "closed" : "-"
                    interface = "-"
                }
            }
            print $0, shown, interface, opens, note
        }
    '
}

# Usage: port_is_open PORT. Succeeds when the firewall that is on lets TCP port PORT in, also when only on one interface or from some
# addresses, and when no firewall is on. If not, $port_closed_by is ufw or firewalld, and $port_deny_rule is the UFW rule that closes
# it, if there is one. Never call it in $(), as it shows debug lines.
port_is_open() {
    port_closed_by=
    port_deny_rule=
    if ! command -v ufw >/dev/null 2>&1; then
        debug "UFW is not installed, so it blocks nothing."
    else
        # UFW can answer in the language of the system, so this asks for English.
        show_read ufw status
        case $(LC_ALL=C ufw status) in
            *'Status: active'*)
                show_read ufw show added
                # UFW uses the first rule that fits, so one that opens the port after a rule that closes it does nothing.
                port_rule=$(LC_ALL=C ufw show added | ufw_rows "$1" | awk -F '\t' '$4 != "-" && !found++ { print ($4 == "closed" ? "-" : "") $2 }')
                case $port_rule in
                    -*) port_closed_by=ufw port_deny_rule=${port_rule#-} ;;
                    '') port_closed_by=ufw ;;
                esac
                debug "UFW is on. First rule for port '$1': $(quoted "${port_rule#-}")."
                ;;
            *) debug "UFW is not on, so it blocks nothing." ;;
        esac
    fi
    if ! command -v firewall-cmd >/dev/null 2>&1 || ! firewall-cmd --quiet --state 2>/dev/null; then
        debug "firewalld is not running, so it blocks nothing."
    elif firewall-cmd --quiet --query-port="$1/tcp" || { [ "$1" -eq 22 ] && firewall-cmd --quiet --query-service=ssh; }; then
        debug "firewalld is running and allows port '$1'."
    else
        debug "firewalld is running and does not allow port '$1'."
        port_closed_by=firewalld
    fi
    [ -z "$port_closed_by" ]
}

# Usage: add_rule RULE NOTE. RULE is written the way "ufw show added" prints it. The same rule made by hand stays as it is, as
# ufw would replace its comment. One with limit or log counts as the same too, as it opens the same. So does one with deny or reject, as
# ufw would replace that with ours.
add_rule() {
    show_read ufw show added
    by_hand=$(ufw show added | ufw_rows | awk -F '\t' -v rule="$1" -v mark="$fus_mark" '
        { same = $1; sub(/^(deny|reject) /, "allow ", same); sub(/^route (deny|reject) /, "route allow ", same) }
        !found && same == rule && index($5, mark) != 1 { print $2; found = 1 }')
    case $by_hand in
        '')
            debug "You have no rule of your own for the same."
            # The rule is plain words, so splitting it is safe.
            # shellcheck disable=SC2086
            run ufw $1 comment "$fus_mark$2" ;;
        deny*|reject*|'route deny'*|'route reject'*)
            warn "Your own rule '$by_hand' closes this. It stays as it is, so nothing opens here. To open it, remove that rule first." ;;
        *) log "Your own rule '$by_hand' is there already. It stays as it is." ;;
    esac
}

# Usage: remove_old_rules PREFIX KEPT. Looks at the rules from these scripts whose note starts with PREFIX.
# Each one whose note is not a line of KEPT is removed, so a changed port or interface leaves nothing behind.
remove_old_rules() {
    prefix=$fus_mark$1
    kept=$2
    show_read ufw show added
    ufw show added | {
        rules_kept=0 rules_gone=0
        while IFS= read -r line; do
            case $line in
                "ufw "*" comment '$prefix"*"'") ;;
                *) continue ;;
            esac
            note=${line#*" comment '$fus_mark"}
            note=${note%"'"}
            if printf '%s\n' "$kept" | grep -qxF -- "$note"; then rules_kept=$((rules_kept + 1)); continue; fi
            rules_gone=$((rules_gone + 1))
            rule=${line#ufw }
            rule=${rule%" comment '"*}
            log "Removing the old rule '$note'."
            # The rule is plain words such as "allow in on eth0 to any port 22 proto tcp", so splitting it is safe.
            # shellcheck disable=SC2086
            case $rule in
                "route "*) run ufw route delete ${rule#route } ;;
                *) run ufw delete $rule ;;
            esac
        done
        debug "Rules with a note that starts with '$prefix': '$rules_kept' still wanted, '$rules_gone' old."
    }
}

# The loader checks this last line, so a file that was cut off is never used.
# <--Febkosq8 common.sh - end-->
