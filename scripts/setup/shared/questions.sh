#!/bin/sh
# Questions, lists to choose from, the status line, and the checks and lookups that two or more scripts use. Needs common.sh.
# https://github.com/febkosq8/utils-scripts
# The scripts in scripts/setup load this file. It does nothing on its own.
# Version: 1.17.2
# shellcheck disable=SC2034,SC2154 # The script and the other shared files set or read these.

# Questions need a terminal. Without one, or with --defaults, the default answer is used.
can_ask() {
    [ "$defaults" -eq 0 ] && ( : </dev/tty ) 2>/dev/null
}

# Usage: not_asked QUESTION ANSWER. Notes the answer that a run without questions uses, and why it asks nothing.
not_asked() {
    not_asked_why='as there is no terminal'
    [ "$defaults" -eq 0 ] || not_asked_why='because of --defaults'
    debug "Not asked, $not_asked_why: \"$1\" Used: ${2:-$none_text}"
}

# Usage: step_name NAME. Sets $step, and $step_shown for text: the same name with a capital first letter.
step_name() {
    step=$1
    step_shown=$(printf '%.1s' "$step" | tr '[:lower:]' '[:upper:]')${step#?}
}

# The status line of proxmox-container.sh and setup-machine.sh. It is on the last row of the terminal, and the rest scrolls above
# it. It is only ever written to /dev/tty. A script that starts it calls status_stop in its $state_hook.
status_pid=
# A script sets this to 1 when programs that it does not know get the terminal, such as apt, which can have a scroll area of its own. Each
# drawing then first sets the rows that scroll again.
# shortcut: when that happens while the cursor is behind the last column, the next letter replaces the one there. Only the screen has that.
status_repair=

# Sets $status_rows and $status_cols. Returns 1 when there can be no status line: without a terminal, or in a small one.
status_size() {
    case ${TERM:-dumb} in dumb) return 1 ;; esac
    if [ "$state_copying" -eq 1 ]; then [ -t 3 ]; else [ -t 1 ]; fi || return 1
    status_size=$(tty_size) || return 1
    status_rows=${status_size% *} status_cols=${status_size#* }
    [ "$status_rows" -ge 10 ] && [ "$status_cols" -ge 40 ]
}

# Usage: status_start TEXT START [STEP]. Starts the status line, or starts it again with other values. That also repairs what a command did
# to the terminal. The time since START, from date +%s, comes behind TEXT, then STEP and the total time.
status_start() {
    status_stop
    status_size || return 0
    status_where=" $1" status_t0=$2 status_step=${3:+" | $3"}
    status_loop &
    status_pid=$!
}

# Ends the status line and clears its row.
status_stop() {
    [ -n "$status_pid" ] || return 0
    # Not TERM, for the same reason as in busy_stop.
    kill -s USR1 "$status_pid" 2>/dev/null || :
    wait "$status_pid" 2>/dev/null || :
    status_pid=
}

# Draws the status line every second, and when the window changes. It also ends when this script is gone.
status_loop() {
    # With exec, no copy of the pipes to the state file stays open here. state_flush would wait for that forever.
    exec 2>/dev/null </dev/null >/dev/tty 3>&- 4>&-
    state_copying=0
    status_nap='' status_seen='' status_on=1
    trap 'status_on=0; kill "$status_nap" || :' USR1
    trap : WINCH
    # A signal for all programs of the terminal must not end this before the row is cleared. status_stop does that.
    trap '' HUP TERM
    while [ "$status_on" -eq 1 ] && kill -0 $$; do
        if ! status_size; then
            [ -z "$status_seen" ] || status_clear
            status_seen=
        else
            # Makes room below the cursor, and lets only the rows above the last one scroll.
            status_area=$(printf '\033D\0337\033[1;%sr\0338\033[A' $((status_rows - 1)))
            if [ "$status_seen" != "$status_size" ]; then
                status_clear
                printf '%s' "$status_area"
                status_seen=$status_size
                status_area=
            elif [ -n "$status_repair" ]; then
                # With the whole screen as the area first, this moves nothing when the area was right.
                status_area=$(printf '\0337\033[r\0338')$status_area
            else
                status_area=
            fi
            # In one go, as the script and its programs write to the terminal at the same time.
            printf '%s\0337\033[%s;1H\033[2K%s\0338' "$status_area" "$status_rows" "$(status_text)"
        fi
        [ "$status_on" -eq 1 ] || break
        sleep 1 &
        status_nap=$!
        wait "$status_nap" || :
    done
    [ -z "$status_seen" ] || status_clear
}

# Lets the whole screen scroll again and clears all below the cursor. An old status line is always there, also when the
# window changed.
status_clear() {
    printf '\0337\033[r\0338\033[J'
}

# Prints the status line, cut to the width. The step is cut first, so both times stay visible. With color it is a bar, which spaces
# fill up to the last column but one.
status_text() {
    status_time=" ($(took "$status_t0"))"
    status_total=" | Total $(took "$state_t0")"
    status_room=$((status_cols - 1 - ${#status_time} - ${#status_total}))
    status_left=$(printf "%.${status_room}s" "$status_where")
    status_room=$((status_room - ${#status_left}))
    status_line=$(printf "%s%s%.${status_room}s%s" "$status_left" "$status_time" "$status_step" "$status_total")
    [ -z "$color_bar" ] || status_line=$(printf "%s%-$((status_cols - 1))s%s" "$color_bar" "$status_line" "$color_off")
    printf '%s' "$status_line"
}

# Usage: find_problem CHECK VALUE. CHECK is a function that prints what is wrong with VALUE, or nothing.
# The text goes into $problem. Options and questions share the CHECK functions.
find_problem() {
    case $2 in
        # Such as an arrow key, or a new line that would hide the rest from a check.
        *[[:cntrl:]]*) problem="Use plain text only, without arrow keys or new lines." ;;
        # The exit trap of the script does not count in $(), so this removes the folder of a check that reads a file with keys.sh.
        *) problem=$(trap '[ -z "$fetch_dir" ] || rm -rf "$fetch_dir"' 0; trap_signals; "$1" "$2") ;;
    esac
}

# Usage: busy_start TEXT. Shows a spinner with TEXT on the terminal when the work until busy_stop takes longer than about 0.3
# seconds. The work stays in this shell. It must print nothing and read nothing from the terminal, so never use it around a
# password. Nothing shows in a run without questions. While kept answers are given again, back_run has a spinner for all of it, which
# this and busy_stop leave alone.
# shortcut: an Enter that is typed during the work leaves a copy of the line. Turn echo off too if that bothers someone.
busy_start() {
    [ -z "$busy_pid$say_off" ] && can_ask || return 0
    case ${TERM:-dumb} in dumb|unknown) return 0 ;; esac
    state_flush
    busy_loop "$1" &
    busy_pid=$!
}

# Ends the spinner. Its line is gone when this returns.
busy_stop() {
    [ -n "$busy_pid" ] && [ -z "$say_off" ] || return 0
    # Not TERM: this script has a trap for that, so a spinner that has just started would lose it and never end.
    kill -s USR1 "$busy_pid" 2>/dev/null || :
    wait "$busy_pid" 2>/dev/null || :
    busy_pid=
}

# Draws the spinner, each time in one go, as a status line can be drawn at the same time. It also ends when this script is gone.
busy_loop() {
    # With exec, no copy of the pipes to the state file stays open here. state_flush would wait for that forever.
    exec 2>/dev/null </dev/null >/dev/tty 3>&- 4>&-
    busy_on=1 busy_naps=0
    trap 'busy_on=' USR1
    busy_text=$1
    busy_width=$(tty_size) || busy_width=
    busy_width=${busy_width#* }
    [ "${busy_width:-0}" -gt 3 ] || busy_width=80
    set -- '|' / - "\\"
    while [ -n "$busy_on" ] && kill -0 $$; do
        if [ "$busy_naps" -ge 3 ]; then
            printf '\r\033[K%s%s%s %.*s' "$color_cyan" "$1" "$color_off" $((busy_width - 3)) "$busy_text"
            set -- "$2" "$3" "$4" "$1"
        fi
        busy_naps=$((busy_naps + 1))
        sleep 0.1 &
        wait $! || :
    done
    [ "$busy_naps" -le 3 ] || printf '\r\033[K'
}

# Usage: find_problem_busy CHECK VALUE. The same as find_problem, with a spinner when the check takes long.
find_problem_busy() {
    busy_start Checking...
    find_problem "$1" "$2"
    busy_stop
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

# Usage: paste_drop [TENTHS]. Reads the rest of a pasted key and drops it, so that no line of it answers a question or gets into an
# error. It stops after a second without input, or TENTHS of one, as a paste can lack its last line. It has a shell of its own, which
# puts the terminal back at every end.
# shortcut: a paste that pauses for over a second gets through. Read on to the END line too if a slow connection needs it.
paste_drop() (
    paste_tty=$(stty -g </dev/tty) || exit 1
    trap 'stty "$paste_tty" </dev/tty' 0
    trap_signals
    stty -icanon -echo min 0 time "${1:-10}" </dev/tty || exit 1
    while [ "$(dd bs=1024 count=1 </dev/tty | wc -c)" -gt 0 ]; do :; done
) 2>/dev/null

# Usage: from_flag LABEL FLAG [VALUE]. Says that a question is left out, as an option has the answer. It says nothing when
# this run asks nothing. Never give it a key or a password.
from_flag() {
    ! can_ask || log "$1: ${3:+'$3', }from $2. Not asked."
}

# Usage: question_text QUESTION. Prints it with the arrow in front that tells a question from a log line.
question_text() {
    printf '%s==>%s %s%s%s\n' "$color_bold$color_cyan" "$color_off" "$color_bold" "$1" "$color_off"
}

# Prints the empty line before a question or a list, on the screen only. There is none right after an error, so that the error
# stays next to the question that is asked again, or when the last line is empty already. Every question calls this before it uses the
# terminal.
question_gap() {
    take_terminal || fail "This script cannot get hold of this terminal, so it cannot read an answer. Start it from a shell prompt, in tmux too: \
without '&' behind it, and without a program such as 'timeout' in front."
    state_flush
    case ${line_before:-} in ERROR|empty_line) ;; *) printf '\n' >/dev/tty ;; esac
    line_before=empty_line
}

# The way back: with $ the user goes back to the question before. A script with more than one question asks them all in one
# function and starts that with back_run. sh cannot jump out of nested functions, so going back ends that function early and
# starts it again from the same values. The answers that stay are then given again, without a word on the screen.
# They are only in these variables, never in a file. Each line has the question, a tab and the answer.
back_key=         # 1 when this is on.
back_hint=        # The line above a typed question that shows the key.
back_told=        # 1 once a line named the key.
back=             # 1 from the $ until the questions start again. Every question then returns at once, with an empty answer.
back_done=        # The questions answered so far.
back_next=        # The ones that still get the same answer again. $say_off is set for as long as that takes.
back_later=       # The ones after the point that the user went back to. Their answers become the defaults.
back_hook=        # A function of the script, called when all answers that stay were given again.
ask_about=        # What the next question is about, on one line, when its text does not say so. An earlier yes then never counts for another
                  # thing.
ask_show=         # A function that prints the lines which the next question is about. It runs when the question comes again after a $.
ask_with=         # The function that reads the answer in ask, when that is not ask_line.
once_count=0
back_tab=$(printf '\t')
back_nl='
'

# Usage: back_run QUESTIONS NAMES. Runs the function QUESTIONS, with a way back. NAMES are the variables that it starts from and
# changes. When $back is set after a question, QUESTIONS returns before it does slow work or prints something itself. It changes
# nothing on the system, or calls back_end first.
back_run() {
    ! can_ask || back_key=1 back_hint="${color_dim}[\$] Back$color_off$back_nl"
    # setup-machine.sh has said it already.
    back_told=${FEBKOSQ8_SETUP_STEPS:+1}
    for back_name in $2; do eval "back_was_$back_name=\${$back_name-}"; done
    while :; do
        back='' save_done=''
        "$1"
        [ -n "$back" ] || break
        # Until the question before is on the screen, as this can look things up again. back_live ends it.
        say_off=
        busy_start 'Going back...'
        say_off=1
        for back_name in $2; do eval "$back_name=\$back_was_$back_name"; done
        back_line=${back_done%"$back_nl"}
        back_line=${back_line##*"$back_nl"}$back_nl
        back_next=${back_done%"$back_line"}
        back_later=$back_line$back_later
        back_done=
    done
    # When the question before does not come again, such as after a lookup that has another result now.
    say_off=
    busy_stop
    back_end
}

# Ends the way back. A script calls it before it changes something on the system between two questions.
back_end() {
    back_key='' back_hint='' back_done='' back_next='' back_later=''
}

# Goes back, or says that there is nothing before this question. Then $back stays empty. An Enter right after the $ is dropped, as it
# would answer the question that comes next.
back_go() {
    paste_drop 3 || :
    if [ -z "$back_done" ]; then
        log "This is the first question, so there is none before it."
    else
        debug "Back to the question before this one."
        back=1 say_off=1
    fi
}

# Sets $back_value to the answer that the question $back_name gets again. Returns 1 when it is another question, or there is none.
back_replay() {
    case $back_next in "$back_name$back_tab"*) ;; *) return 1 ;; esac
    back_value=${back_next%%"$back_nl"*}
    back_value=${back_value#*"$back_tab"}
}

# Call it before a question is shown. An answer that was not used again is only a default from here on.
back_live() {
    if [ -z "$say_off" ]; then
        [ -n "$back_told" ] || [ -z "$back_key" ] || log 'Press $ to go back to the question before.'
        back_told=1
        return 0
    fi
    say_off=
    busy_stop
    back_later=$back_next$back_later
    back_next=
    [ -z "$back_hook" ] || "$back_hook"
}

# Sets $back_value to the answer that the question $back_name had before the user went back. Returns 1 when there is none.
back_earlier() {
    back_rest=$back_later
    while [ -n "$back_rest" ]; do
        back_line=${back_rest%%"$back_nl"*}
        back_rest=${back_rest#*"$back_nl"}
        case $back_line in "$back_name$back_tab"*) back_value=${back_line#*"$back_tab"}; return 0 ;; esac
    done
    return 1
}

# Usage: back_keep ANSWER. Keeps the answer to the question $back_name, and for the next run the one to a question with a $save_name.
back_keep() {
    # After the row Other, the value that is typed next is the one to save.
    case $save_name:$1 in
        :*|*:other) ;;
        *) save_done=$save_done$save_name$back_tab$(save_allowed "$1")$back_nl ;;
    esac
    [ -n "$back_key" ] || return 0
    back_done=$back_done$back_name$back_tab$1$back_nl
    if [ -n "$say_off" ]; then
        back_next=${back_next#*"$back_nl"}
    elif back_earlier; then
        back_later=${back_later%"$back_line$back_nl$back_rest"}$back_rest
    fi
}

# Answers for the next run. A script gives a question a fixed short name with save_as, right before it. Its answer then goes into
# <script>-answers.txt in the state folder, and a later run can have it as the default. Without a name nothing is saved. Never name a
# question about root or password login, sudo without a password, Docker without sudo, a key or where one comes from, or one that
# asks if the script may go on.
save_as=          # The name of the next question.
save_without=     # The rows of the next tick that are never saved and never read.
save_name=        # The same two, for the question that is asked now.
save_leave=
save_used=        # 1 when $back_value is from the last run.
save_done=        # The answers of this run. Each line has the name, a tab and the answer.
save_lines=       # The ones of the last run, and when that was.
save_time=
save_from=        # $save_lines, once the user said yes to them.

# Every question starts with this, so a name and what it is about never count for a later question.
save_begin() {
    back_about=${ask_about:+ $ask_about} ask_about=
    save_name=$save_as save_leave=$save_without save_as='' save_without='' save_used=''
}

# Usage: save_allowed ANSWER. Prints it without the rows in $save_leave.
save_allowed() {
    if [ -z "$save_leave" ]; then printf '%s\n' "$1"; return 0; fi
    printf '%s\n' "$1" | awk -v leave=" $save_leave " '
        { gsub(/[|]/, " | "); for (i = 1; i <= NF; i++) if (!index(leave, " " $i " ")) kept = kept (kept == "" ? "" : " ") $i; print kept }'
}

# Reads the answers of the last run into $save_lines, which stays empty when there are none that can be used. With sudo the file is in a
# folder of the user, so it is read as that user, and only a small plain file of that user counts. It is only text, and is never run.
save_read() {
    save_lines=
    can_ask && [ -n "$state_file" ] || return 0
    save_file=$state_dir/$state_script-answers.txt
    # shellcheck disable=SC2016 # The inner shell expands these.
    save_text=$(state_as sh -c '[ -f "$1" ] && [ ! -L "$1" ] && [ -O "$1" ] && [ "$(wc -c <"$1")" -le 16384 ] &&
        dd if="$1" bs=16384 count=1' sh "$save_file" 2>/dev/null </dev/null) || save_text=
    # Files of earlier versions do not have the lines of fus_tag.
    save_text=$(printf '%s\n' "$save_text" | sed '/^#/d')
    save_time=${save_text%%"$back_nl"*}
    if printf '%s\n' "$save_time" | grep -Eq '^[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC$' &&
        ! has_control "$(printf '%s' "$save_text" | tr -d '\n\t')"; then
        save_lines=$(printf '%s\n' "$save_text" | grep -E "^[a-z0-9-]+$back_tab") || :
        save_lines=$save_lines${save_lines:+$back_nl}
    fi
    debug "Answers of the last run in '$save_file': $(if [ -n "$save_lines" ]; then echo "from '$save_time'"; else echo 'none that can be used'; fi)."
}

# Asks if the answers of the last run become the defaults. Call it only when there are $save_lines.
save_offer() {
    save_from=
    ask_yes "Use your answers from the last run on '$save_time' as the defaults?" y
    [ "$answer" -eq 0 ] || save_from=$save_lines
}

# Sets $back_value to the answer of the last run to the question $save_name. Returns 1 when there is none.
save_find() {
    [ -n "$save_name" ] || return 1
    case $back_nl$save_from in *"$back_nl$save_name$back_tab"*) ;; *) return 1 ;; esac
    back_value=$back_nl$save_from
    back_value=${back_value#*"$back_nl$save_name$back_tab"}
    back_value=$(save_allowed "${back_value%%"$back_nl"*}")
    save_used=1
    debug "Answer of the last run for '$save_name': $(quoted "$back_value")."
}

# Usage: save_dropped WHY. Says that the answer in $back_value cannot be the default. It says nothing about one of this run.
save_dropped() {
    [ -z "$save_used" ] || log "Your answer from the last run does not fit anymore, so it is not the default. $1"
}

# Writes the answers of this run for the next one. Call it once, after the user said yes to all of them. The new file takes the place of
# the old one, so a link planted there is replaced and not followed.
save_write() {
    can_ask && [ -n "$state_file" ] && [ -n "$save_done" ] || return 0
    save_file=$state_dir/$state_script-answers.txt
    # shellcheck disable=SC2016 # The inner shell expands these.
    if printf '%s\n%s\n%s' "$(fus_tag "answers of the last run of $state_script")" "$(utc_time)" "$save_done" | state_as sh -c 'umask 077
new=
trap "[ -z \"\$new\" ] || rm -f \"\$new\"" 0
trap "exit 1" HUP INT QUIT TERM
[ ! -d "$1" ] && new=$(mktemp "$1.XXXXXX") || exit 1
cat >"$new" && mv -f "$new" "$1" || exit 1' sh "$save_file" 2>/dev/null; then
        log "Your answers are saved in '$save_file'. The next run can use them as the defaults."
    else
        warn "Could not save your answers in '$save_file', so the next run cannot use them."
    fi
}

# Usage: once NAMES COMMAND ARGS... Runs a command that reads something slow and sets the variables NAMES, with $problem as one of
# them. With a way back, the same command then only sets them again. After a problem it runs again, but not for a kept answer.
once() {
    [ -n "$back_key" ] || { shift; "$@"; return 0; }
    once_names=$1 once_at=1 once_text='' once_problem=''
    shift
    while [ "$once_at" -le "$once_count" ]; do
        eval "once_text=\$once_text_$once_at once_problem=\$once_problem_$once_at"
        if [ "$once_text" = "$*" ]; then
            [ -z "$once_problem" ] || [ -n "$say_off" ] || break
            for once_name in $once_names; do eval "$once_name=\$once_${once_name}_$once_at"; done
            return 0
        fi
        once_at=$((once_at + 1))
    done
    "$@"
    [ "$once_at" -le "$once_count" ] || once_count=$once_at
    eval "once_text_$once_at=\$*"
    for once_name in $once_names; do eval "once_${once_name}_$once_at=\${$once_name-}"; done
}

# Usage: ask QUESTION DEFAULT CHECK. Asks again until CHECK finds nothing wrong. The reply goes into $answer.
ask() {
    save_begin
    ask_lines=$ask_show ask_show=
    [ -z "$back" ] || { answer=; return 0; }
    if ! can_ask; then
        answer=$2
        not_asked "$1" "$answer"
        check "$3" "$answer"
        return 0
    fi
    back_name="ask: $1$back_about"
    if back_replay; then
        find_problem "$3" "$back_value"
        if [ -z "$problem" ]; then
            answer=$back_value
            back_keep "$answer"
            return 0
        fi
    fi
    # Its lines were printed without a word when the answers before it were given again.
    [ -n "$say_off" ] || ask_lines=
    back_live
    [ -z "$ask_lines" ] || "$ask_lines"
    ask_default=$2 ask_none=
    if { back_earlier || save_find; } && [ -n "$back_value" ]; then
        find_problem_busy "$3" "$back_value"
        if [ -n "$problem" ]; then
            save_dropped "$problem"
        else
            ask_default=$back_value
            # Enter keeps that answer. Where an empty one is fine too, that then needs a word.
            [ -n "$2" ] || find_problem "$3" ''
            [ -n "$2$problem" ] || ask_none=1
        fi
    fi
    if [ -n "$ask_none" ]; then
        kept_check=$3
        ask_line "${1%. Leave empty for none}. Enter keeps it, none clears it" "$ask_default" check_kept
        case $answer in none|"$none_text") answer= ;; esac
    else
        "${ask_with:-ask_line}" "$1" "$ask_default" "$3"
    fi
    [ -z "$back" ] || return 0
    back_keep "$answer"
    debug "Answer to \"$1\": ${answer:-$none_text} (default: ${ask_default:-$none_text})"
}

# Call it before a typed question is shown, and then ask_read. With a way back, the terminal hands over the text at each $ from here on,
# and not only at Enter. The editing of the line stays with the terminal.
# shortcut: a $ that is typed before that, such as during a slow check, needs an Enter. Read single keys if that bothers someone.
ask_open() {
    [ -n "$back_key" ] || return 0
    ask_pid=''
    ask_dir=$(mktemp -d) && mkfifo "$ask_dir/line" && exec 5<>"$ask_dir/line" && rm -rf "$ask_dir" && ask_tty=$(stty -g </dev/tty) &&
        stty eol '$' </dev/tty || fail "Could not get the terminal ready for a question."
}

# Reads a line from the terminal into $answer. Returns 1 at the end of the input. With a way back, it also returns at a $ that is
# typed first, and $ask_enter is then empty.
# dd reads what the terminal hands over, as read would wait for the Enter. It runs beside this shell, as only wait ends at once at
# any signal. The text goes through a pipe, never through a file. The mark shows where it ends there, and if there was an Enter. It is
# more than byte 1, as Ctrl-A types that.
# Keys from before the question, such as early Enters, can come as many lines in one go on Linux. The first line is the answer and the
# others are dropped. Only the start of a pasted key among them counts, so that ask_line drops the rest of that key too.
ask_mark=$(printf '\001')$$
ask_read() {
    ask_enter=1
    [ -n "$back_key" ] || { read -r answer </dev/tty; return; }
    answer=
    while :; do
        dd bs=4096 count=1 </dev/tty >&5 2>/dev/null &
        ask_pid=$!
        wait "$ask_pid" || :
        ask_pid=
        printf '%s\n' "$ask_mark" >&5
        IFS= read -r ask_part <&5
        case $ask_part in
            *"$ask_mark") ask_enter='' ask_part=${ask_part%"$ask_mark"} ;;
            *)
                ask_enter=1 ask_rest=
                while [ "$ask_rest" = "${ask_rest%"$ask_mark"}" ]; do
                    IFS= read -r ask_rest <&5
                    case $ask_rest in *-----BEGIN*) ask_part=$ask_rest ;; esac
                done ;;
        esac
        answer=$answer$ask_part
        [ -z "$ask_enter" ] || break
        [ -n "$ask_part" ] || { ask_restore; return 1; }
        [ "$answer" != '$' ] || break
    done
    ask_restore
    # Without the spaces around it, as read does it.
    read -r answer <<EOF
$answer
EOF
}

# Puts the terminal back as it was before ask_open.
ask_restore() {
    [ -z "$ask_pid" ] || { kill "$ask_pid" && wait "$ask_pid"; } 2>/dev/null || :
    [ -z "$ask_tty" ] || stty "$ask_tty" </dev/tty 2>/dev/null || :
    exec 5>&-
    rm -rf "$ask_dir"
    ask_dir='' ask_tty=''
}

# Reads one key into $answer for a yes/no question, which needs no Enter. It is empty for Enter alone. Call it after tick_raw. It then
# puts the terminal back.
# shortcut: an Enter that comes over 0.3 seconds after the letter answers the next question. A longer wait would show.
ask_key() {
    ask_enter=1 tick_key=
    tick_cr=$(printf '\r') tick_eot=$(printf '\004')
    while [ -z "$tick_key" ]; do tick_read; done
    answer=$tick_key
    case $answer in
        [YyNn])
            printf '%s\n' "$answer" >/dev/tty
            drop_word ;;
        "$tick_cr"|"$back_nl") answer=; printf '\n' >/dev/tty ;;
        "$tick_eot") tick_end; fail "The terminal sent no more input." ;;
        *)
            # An arrow key must not go to the screen. The error names any other key.
            if [ "$back_key$answer" = '1$' ]; then printf '$\n'; else printf '\n'; fi >/dev/tty
            # What comes right behind a wrong key goes too, such as a y inside another word. A pasted key starts with a dash.
            case $answer in -) paste_drop ;; *) paste_drop 3 ;; esac || : ;;
    esac
    tick_end
}

# Drops what comes right behind the letter of a yes/no question. Many people type yes, or an Enter behind the y. That must not answer the
# next question.
drop_word() {
    stty min 0 time 3 </dev/tty 2>/dev/null || :
    while [ -n "$tick_key" ] && [ "$tick_key" != "$tick_cr" ] && [ "$tick_key" != "$back_nl" ]; do tick_read; done
}

# Usage: ask_line QUESTION DEFAULT CHECK. The part of ask that reads the answer.
ask_line() {
    ask_shown=${2:+ [$2]}
    # The capital letter is the default.
    case $3:$2 in
        check_yes:[Yy]*) ask_shown=; set -- "$1 (Y/n)" "$2" "$3" ;;
        check_yes:*) ask_shown=; set -- "$1 (y/N)" "$2" "$3" ;;
    esac
    while :; do
        question_gap
        ask_single=
        if [ "$3" = check_yes ] && tick_raw; then ask_single=1; else ask_open; fi
        printf '%s%s%s: ' "$back_hint" "$(question_text "$1")" "$ask_shown" >/dev/tty
        if [ -n "$ask_single" ]; then ask_key; else ask_read || fail "The terminal sent no more input."; fi
        line_before=
        if [ "$back_key$answer" = '1$' ]; then
            answer=
            [ -n "$ask_enter" ] || printf '\n' >/dev/tty
            back_go
            [ -z "$back" ] || return 0
            continue
        fi
        answer=${answer:-$2}
        case $answer in
            *-----BEGIN*)
                paste_drop || fail "A key was pasted, and the rest of it could not be skipped. Give the path of a key file, not the key itself."
                problem="That is a key, not an answer, so all of the paste was dropped. For a key, give the full path of its file." ;;
            *) find_problem_busy "$3" "$answer" ;;
        esac
        [ -n "$problem" ] || break
        error "$problem"
    done
}

check_yes() {
    case $1 in
        [Yy]|[Yy][Ee][Ss]|[Nn]|[Nn][Oo]) ;;
        *) printf "Answer y for yes or n for no, not '%s'.\n" "$1" ;;
    esac
}

# Usage: ask_yes QUESTION DEFAULT. DEFAULT is y or n, and shown as a capital. $answer becomes 1 for yes or 0 for no.
ask_yes() {
    ask "$1" "$2" check_yes
    case $answer in [Yy]*) answer=1 ;; *) answer=0 ;; esac
}

# Usage: ask_buttons QUESTION DEFAULT YES_LABEL NO_LABEL. The same with two buttons side by side, for the last question before a script
# changes something. The keys y and n work too. Without single keys it is a normal yes/no question.
ask_buttons() {
    button_yes=$3 button_no=$4
    ask_with=button_line
    ask_yes "$1" "$2"
    ask_with=
}

# Usage: button_line QUESTION DEFAULT CHECK. The part of ask that reads the answer.
button_line() {
    while :; do
        question_gap
        tick_look
        if { [ "${tick_size#* }" -gt 0 ] && [ "${tick_size#* }" -le 26 ]; } || ! tick_raw; then
            ask_line "$@"
            return 0
        fi
        button_keys "$1" "$2"
        if [ -n "$tick_back" ]; then
            answer=
            [ -z "$back" ] || return 0
            continue
        fi
        find_problem "$3" "$answer"
        [ -n "$problem" ] || return 0
        error "$problem"
    done
}

# Usage: button_keys QUESTION DEFAULT. Call it after tick_raw. Reads keys until Enter, y, n, a wrong key, or a $ that goes back, and then
# puts the terminal back. The answer goes into $answer.
# shortcut: a window that gets narrower than the help line leaves a part of the old lines. Count them as in tick_keys if it matters.
button_keys() {
    tick_seq='' tick_back='' button_up=''
    tick_esc=$(printf '\033') tick_cr=$(printf '\r') tick_eot=$(printf '\004')
    case $2 in [Yy]*) button_at=y button_hint='(Y/n)' ;; *) button_at=n button_hint='(y/N)' ;; esac
    question_text "$1 $button_hint" >/dev/tty
    tick_undo=$(printf '\033[?25h')
    printf '\033[?25l' >/dev/tty
    while :; do
        button_draw
        while :; do
            tick_read
            tick_seq=${tick_key:+$tick_seq$tick_key}
            case $tick_seq in
                # Nothing yet, or a part of a key such as an arrow. The rest follows.
                ''|"$tick_esc"|"${tick_esc}O"|"${tick_esc}["|"${tick_esc}["*[0-9\;]) continue ;;
                "${tick_esc}[D"|"${tick_esc}OD") button_at=y ;;
                "${tick_esc}[C"|"${tick_esc}OC") button_at=n ;;
                "$tick_esc"*) tick_seq=; continue ;;
                "$tick_cr"|"$back_nl") answer=$button_at; tick_end; return 0 ;;
                [YyNn])
                    answer=$tick_seq
                    case $answer in [Yy]) button_at=y ;; *) button_at=n ;; esac
                    button_draw
                    drop_word
                    tick_end
                    return 0 ;;
                "$tick_eot") tick_end; fail "The terminal sent no more input." ;;
                *)
                    answer=$tick_seq
                    if [ "$back_key$answer" = '1$' ]; then
                        tick_end
                        tick_back=1
                        back_go
                        return 0
                    fi
                    # As in ask_key, what comes right behind a wrong key goes too. A pasted key starts with a dash.
                    case $answer in -) paste_drop ;; *) paste_drop 3 ;; esac || :
                    tick_end
                    return 0 ;;
            esac
            tick_seq=
            break
        done
    done
}

# Draws the buttons and their help line, in one go, as a status line can be drawn at the same time. The next time it takes out the old ones.
button_draw() {
    if [ "$button_at" = y ]; then
        button_text="  > ${color_bar}[$button_yes]$color_off    [$button_no]"
    else
        button_text="    [$button_yes]  > ${color_bar}[$button_no]$color_off"
    fi
    printf '%s%s\n%s%.*s%s\n' "$button_up" "$button_text" "$color_dim" "$tick_width" \
        "[Left/Right] Choose   [Enter] Accept${back_key:+   [\$] Back}" "$color_off" >/dev/tty
    button_up=$(printf '\033[2A\r\033[2M')
}

# Usage: ask_size QUESTION DEFAULT CHECK. For a size in MB, such as "Memory of the container in MB". Tab switches the question to GB and
# back. The answer, the default and what CHECK gets are always in MB. CHECK can say what was typed: $size_typed in $size_unit.
ask_size() {
    ask_with=size_line
    ask "$1" "$2" "$3"
    ask_with='' size_unit=MB
}
size_unit=MB
size_typed=
size_del=$(printf '\177')
size_bs=$(printf '\b')

# Usage: size_line QUESTION DEFAULT CHECK. The part of ask that reads the answer. Without single keys it is a normal question in MB.
size_line() {
    size_unit=MB
    while :; do
        question_gap
        tick_look
        # The longest default, the 9 digits that fit an answer, and the rest of the line. It must never wrap.
        if [ "$tick_width" -lt $((${#1} + ${#2} + 24)) ] || [ "$tick_width" -lt 56 ] || ! tick_raw; then
            size_unit=MB
            ask_line "$@"
            return 0
        fi
        size_keys "$1" "$2"
        if [ -n "$tick_back" ]; then
            answer=
            [ -z "$back" ] || return 0
            continue
        fi
        answer=${size_typed:-$2}
        # A default that is no whole number of GB was shown in MB.
        [ "$size_unit" = MB ] || [ -n "$size_typed" ] || [ $(($2 % 1024)) -ne 0 ] || size_typed=$(($2 / 1024))
        [ "$size_unit" = MB ] || ! in_range "$size_typed" 0 999999999 || answer=$((size_typed * 1024))
        find_problem "$3" "$answer"
        [ -n "$problem" ] || break
        error "$problem"
    done
    [ "$size_unit" = MB ] || [ -z "$size_typed" ] || log "${1%% *}: '$size_typed GB' ('$answer' MB)"
}

# Usage: size_keys QUESTION DEFAULT. Call it after tick_raw. Reads keys until Enter, or a $ that goes back, and then puts the terminal
# back. The digits go into $size_typed. Other keys than the ones in the help line do nothing.
# shortcut: a window that gets narrower than the question leaves a part of the old line. Count its lines as in tick_keys if it matters.
size_keys() {
    size_typed='' size_top='' tick_seq='' tick_back=''
    tick_esc=$(printf '\033') tick_cr=$(printf '\r') tick_eot=$(printf '\004')
    # At every end, this takes out the help line.
    tick_undo=$(printf '\n\r\033[K')
    while :; do
        if [ "$size_unit" = MB ]; then
            size_text=$1 size_now=$2 size_help='Switch to GB'
        else
            size_text="${1%% in MB*} in GB${1#* in MB}" size_now="$2 MB" size_help='Switch to MB'
            [ $(($2 % 1024)) -ne 0 ] || size_now=$(($2 / 1024))
        fi
        size_help="[Tab] $size_help   [Enter] Accept${back_key:+   [\$] Back}"
        # In one go, as a status line can be drawn at the same time. The cursor ends behind the digits.
        printf '%s%s [%s]: %s\n\r\033[K%s\033[A\r\033[%sC' "$size_top" "$(question_text "$size_text")" "$size_now" "$size_typed" \
            "$color_dim$size_help$color_off" $((${#size_text} + ${#size_now} + ${#size_typed} + 9)) >/dev/tty
        size_top=$(printf '\r\033[K')
        while :; do
            tick_read
            tick_seq=${tick_key:+$tick_seq$tick_key}
            case $tick_seq in
                # Part of a key such as Delete, which has a digit in it. The rest follows.
                "$tick_esc"|"${tick_esc}O"|"${tick_esc}["|"${tick_esc}["*[0-9\;]) continue ;;
                [0-9]) [ "${#size_typed}" -lt 9 ] || { tick_seq=; continue; }; size_typed=$size_typed$tick_seq ;;
                "$back_tab") if [ "$size_unit" = MB ]; then size_unit=GB; else size_unit=MB; fi ;;
                "$size_del"|"$size_bs") size_typed=${size_typed%?} ;;
                "$tick_cr"|"$back_nl") tick_end; return 0 ;;
                '$')
                    [ -n "$back_key" ] || { tick_seq=; continue; }
                    tick_end
                    tick_back=1
                    back_go
                    return 0 ;;
                "$tick_eot") tick_end; fail "The terminal sent no more input." ;;
                # The start of a pasted key. Its digits and lines must not become answers.
                -) paste_drop || :; tick_seq=; continue ;;
                *) tick_seq=; continue ;;
            esac
            tick_seq=
            break
        done
    done
}

# Usage: ask_kept QUESTION NOW CHECK. For a list that may be empty. NOW is what an earlier run set. Enter keeps that.
ask_kept() {
    kept_check=$3
    if [ -n "$2" ]; then
        ask "$1. Enter keeps what is set now, none clears it" "$2" check_kept
        case $answer in none|"$none_text") answer= ;; esac
    else
        ask "$1. Leave empty for none" '' "$3"
    fi
}

check_kept() {
    case $1 in none|"$none_text") ;; *) "$kept_check" "$1" ;; esac
}

# Usage: only_one LIST. Prints the entry of LIST, one per line, when it is the only one and a question could be asked. As the
# default of choose, it is used right away.
only_one() {
    ! can_ask || [ "$(printf '%s\n' "$1" | wc -l)" -ne 1 ] || printf '%s\n' "$1"
}

check_number() {
    case $1 in
        ''|0*|*[!0-9]*|????*) ;;
        *) [ "$1" -gt "$tick_count" ] || return 0 ;;
    esac
    printf "Enter a number from 1 to '%s', not '%s'.\n" "$tick_count" "$1"
}

# Usage: choose QUESTION DEFAULT ENTRIES [HEADER]. Shows a list where one entry can be chosen. ENTRIES has one entry per
# line: the value, then an optional text. The value goes into $answer. With a tab behind the value, the row shows only the
# text behind the tab. HEADER is a line above the rows. A default that is the only entry is used right away. The log line
# has only the first sentence of QUESTION.
choose() {
    save_begin
    [ -z "$back" ] || { answer=; return 0; }
    answer=$2
    can_ask || { not_asked "$1" "$answer"; return 0; }
    choose_values=$(printf '%s\n' "$3" | awk '{ if (!sub(/\t.*/, "")) $0 = $1; print }')
    tick_entries=$(printf '%s\n' "$3" | awk '{ sub(/^[^\t]*\t/, ""); print }')
    list_head=${4-}
    tick_count=$(printf '%s\n' "$3" | wc -l | tr -d ' ')
    tick_side=5
    choose_default=$(choose_row "$2")
    if [ "$tick_count" -eq 1 ] && [ -n "$choose_default" ]; then
        log "${1%%. *}: $(choose_shown). There is no other choice."
        return 0
    fi
    back_name="choose: $1$back_about"
    if back_replay && [ -n "$(choose_row "$back_value")" ]; then
        answer=$back_value
        back_keep "$answer"
        [ "$answer" != other ] || save_as=$save_name
        return 0
    fi
    back_live
    if back_earlier || save_find; then
        choose_earlier=$(choose_row "$back_value")
        if [ -z "$choose_earlier" ] && [ -n "$save_used" ]; then
            # The question after the row Other has it as the default then.
            choose_earlier=$(choose_row other)
            [ -n "$choose_earlier" ] || save_dropped "'$back_value' is not in the list."
        fi
        choose_default=${choose_earlier:-$choose_default}
    fi
    debug "Choices for \"$1\": $(printf '%s\n' "$choose_values" | paste -sd , - | sed 's/,/, /g') (default: $(printf '%s\n' "$choose_values" | awk -v at="$choose_default" -v none="$none_text" 'NR == at { found = $0 } END { print (found == "" ? none : found) }'))"
    while :; do
        question_gap
        tick_back=
        if tick_start "$1" choose_rows; then
            tick_at=${choose_default:-1}
            tick_keys "$1" choose_rows
            answer=$tick_at
        else
            debug "The list gets numbers, as this terminal has no single keys or is too small for it."
            tick_at=0
            tick_side=6
            tick_look
            choose_rows
            ask_line "$1. Number from 1 to '$tick_count'" "$choose_default" check_number
        fi
        [ -z "$back" ] || { answer=; return 0; }
        [ -n "$tick_back" ] || break
    done
    answer=$(printf '%s\n' "$choose_values" | awk -v at="$answer" 'NR == at')
    back_keep "$answer"
    # With "other", the script asks for the value next. That question then has the same name for the answers of the last run.
    if [ "$answer" = other ]; then save_as=$save_name; else log "${1%%. *}: $(choose_shown)"; fi
}

# Prints the answer of choose for a log line.
choose_shown() {
    if [ "$answer" = none ]; then printf '%s\n' "$none_text"; else printf '%s\n' "$answer"; fi
}

# Usage: choose_row VALUE. Prints the number of the row with this value, or nothing.
choose_row() {
    printf '%s\n' "$choose_values" | awk -v want="$1" '$0 "" == want { print NR; exit }'
}

# Prints the rows of choose: numbered when tick_at is 0, or else with a pointer at row tick_at. The default has a mark behind
# its first column.
choose_rows() {
    table_fit "${choose_default:-0}" | awk -v at="$tick_at" -v first="${choose_default:-0}" \
        -v head="$color_bold$color_magenta" -v dim="$color_dim" -v cyan="$color_cyan" -v off="$color_off" '
        { kind = substr($0, 1, 1); text = substr($0, 2); side = at > 0 ? "    " : "     " }
        kind == "#" { print side head text off; next }
        kind == "=" { n++; side = at == 0 ? sprintf("%3d) ", n) : (n == at ? cyan "  >" off : "   ") " " }
        {
            # The color comes last, as its codes take no room.
            if (n == first && !marked && (mark = index(text, "(default)"))) {
                marked = 1
                text = substr(text, 1, mark - 1) dim "(default)" off substr(text, mark + 9)
            }
            print side text
        }'
}

# Usage: choose_jump DIGIT. Moves to the row with that number. A second digit makes a number such as 12, if there is one.
choose_jump() {
    choose_typed=$choose_typed$1
    [ "$choose_typed" -le "$tick_count" ] || choose_typed=$1
    if [ "$choose_typed" -ge 1 ] && [ "$choose_typed" -le "$tick_count" ]; then tick_at=$choose_typed; else choose_typed=; fi
}

# Usage: table_rows HEADER ROWS. Lines up the columns of a list for choose or tick. HEADER has the column names, with | between
# them, such as 'User|ID|Home'. ROWS has one row per line, with a tab between the cells. The first cell is the value of the
# row, without spaces. The header goes into $table_head and the rows into $table_body. A cell that is empty or only a - shows
# $none_text, so take a value for a command from the rows before this, not from such a cell.
table_rows() {
    table_body=$(printf '%s\n%s\n' "$1" "$2" | awk -v none="$none_text" '
        NR == 1 { gsub(/[|]/, "\t"); columns = split($0, cell, "\t") }
        {
            cells = split($0, cell, "\t")
            # Without any row there is one empty line, which must not become an entry.
            if ($0 != "") for (i = 1; i <= columns; i++) if (cell[i] == "-" || (i > 1 && cell[i] == "")) cell[i] = none
            if ($0 != "" && cells < columns) cells = columns
            for (i = 1; i <= cells; i++) {
                row[NR] = row[NR] (i > 1 ? "\t" : "") cell[i]
                if (length(cell[i]) > width[i]) width[i] = length(cell[i])
            }
        }
        END {
            for (n = 1; n <= NR; n++) {
                cells = split(row[n], cell, "\t")
                line = ""
                for (i = 1; i <= cells; i++) line = line sprintf("%-" (width[i] + 2) "s", cell[i])
                sub(/ +$/, "", line)
                print line
            }
        }')
    table_head=$(printf '%s\n' "$table_body" | head -n 1)
    table_body=$(printf '%s\n' "$table_body" | tail -n +2)
}

# Prints the rows in $table_body with their value and a tab in front, for a list with a row that chooses nothing, or a row Other or File.
# Such a row fills the columns like the others, with - for table_rows where it has nothing to show. The values are none, other and file.
row_values() {
    printf '%s\n' "$table_body" | awk -v none="$none_text" '{ print ($1 == none ? "none" : $1 ~ /^(Other|File)$/ ? tolower($1) : $1) "\t" $0 }'
}

# Usage: table_fit DEFAULT_ROW. Makes the table in $list_head and $tick_entries fit a screen of $tick_width columns, next to the
# $tick_side columns that the pointer and the box take. Each printed line starts with # for the header, = for the first line of a row,
# or + for a line that goes on with the row above it. The columns are where the header has two or more spaces before a name.
# A cell that is too long goes on below itself, in its own column. A list with commas then has one entry on each line. The two widest
# columns share the room in the way that gives the fewest lines. When all of it needs more than $tick_max lines, long cells
# end in ... instead. DEFAULT_ROW is the number of the row that gets the mark (default), or 0.
# shortcut: some versions of awk count bytes, so a cell with other letters than a to z can be a bit too short or split in a letter.
table_fit() {
    printf '%s\n%s\n' "$list_head" "$tick_entries" | awk -v room=$((tick_width - tick_side)) -v max="${tick_max:-0}" -v first="$1" '
        # Splits a text into part[column, 1] and on. Returns how many there are. broken counts the words that were split.
        function wrap(text, wide, column,    n, at, cut, list) {
            if (short && length(text) > wide) text = substr(substr(text, 1, wide > 3 ? wide - 3 : 0) "...", 1, wide)
            list = length(text) > wide && text ~ /^[^ ]+(, [^ ]+)+$/
            do {
                cut = length(text)
                if (list && (at = index(text, ", "))) cut = at
                if (cut > wide) {
                    cut = wide
                    for (at = wide + 1; at > 1 && substr(text, at, 1) != " "; at--) { }
                    if (at > 1) cut = at - 1; else broken++
                }
                part[column, ++n] = substr(text, 1, cut)
                text = substr(text, cut + 1)
                sub(/^ +/, "", text)
            } while (text != "")
            return n
        }
        # Splits all cells of a row. Returns how many lines it needs.
        function height(row,    i, most) {
            if (whole[row]) return parts[1] = wrap(cell[row, 1], room, 1)
            for (i = 1; i <= columns; i++) if ((parts[i] = wrap(cell[row, i], width[i], i)) > most) most = parts[i]
            return most
        }
        function lines(    row, sum) { for (row = 1; row <= NR; row++) sum += height(row); return sum }
        NR == 1 {
            columns = start[1] = 1
            for (text = $0; match(text, /  +/); text = substr(text, RSTART + RLENGTH)) {
                start[columns + 1] = start[columns] + RSTART + RLENGTH - 1
                columns++
            }
        }
        {
            # A row such as "Another port" has no other columns, and can be longer than the first one.
            whole[NR] = columns > 1 && (substr($0, start[2] - 2, 2) ~ /[^ ]/ || substr($0, start[2]) ~ /^ *$/)
            for (i = 1; i <= columns; i++) {
                text = i == columns || whole[NR] ? substr($0, start[i]) : substr($0, start[i], start[i + 1] - start[i])
                sub(/ +$/, "", text)
                if (i == 1 && first > 0 && NR == first + 1) text = text " (default)"
                cell[NR, i] = text
                if (!whole[NR] && length(text) > width[i]) width[i] = length(text)
            }
        }
        END {
            free = room - 2 * (columns - 1)
            if (columns == 1 && width[1] > room) width[1] = room
            for (i = 1; i <= columns; i++) {
                free -= width[i]
                if (width[i] > width[a]) { b = a; a = i } else if (width[i] > width[b]) b = i
            }
            if (columns > 1 && free < 0) {
                free += width[a] + width[b]
                # Next to other wide columns, those two still get about 8 each.
                while (free < 16 && free < width[a] + width[b]) {
                    most = 0
                    for (i = 1; i <= columns; i++) if (i != a && i != b && width[i] > width[most]) most = i
                    if (width[most] < 2) break
                    width[most]--
                    free++
                }
                if (free < 2) free = 2
                if (width[a] + width[b] > free) {
                    for (try = 1; try < free; try++) {
                        width[a] = try; width[b] = free - try; broken = 0
                        cost = lines() + 2 * broken
                        if (!best || cost < best) { best = cost; keep = try }
                    }
                    width[a] = keep; width[b] = free - keep
                    # No column keeps room that it does not use.
                    used[a] = used[b] = 0
                    for (row = 1; row <= NR; row++) if (!whole[row]) {
                        height(row)
                        for (n = 1; n <= parts[a]; n++) if (length(part[a, n]) > used[a]) used[a] = length(part[a, n])
                        for (n = 1; n <= parts[b]; n++) if (length(part[b, n]) > used[b]) used[b] = length(part[b, n])
                    }
                    width[a] = used[a]; width[b] = used[b]
                }
            }
            short = max > 0 && lines() > max
            for (row = 1; row <= NR; row++) {
                if (row == 1 && cell[1, 1] == "") continue
                most = height(row)
                for (n = 1; n <= most; n++) {
                    text = ""
                    if (whole[row]) text = part[1, n]
                    else for (i = 1; i <= columns; i++) text = text sprintf("%-" (width[i] + 2) "s", n <= parts[i] ? part[i, n] : "")
                    sub(/ +$/, "", text)
                    print (row == 1 ? "#" : n == 1 ? "=" : "+") text
                }
            }
        }'
}

# Usage: tick QUESTION TICKED ENTRIES CHECK HEADER [VALUES] [EDITS]. Shows a list where several entries can be ticked. TICKED has the
# values that start ticked. ENTRIES has one entry per line: the value, then a text. HEADER is a line above the rows. Line the
# rows up with it first, such as with table_rows. VALUES has one word for each entry, for rows that do not start with their value.
# The ticked values go into $answer. EDITS, also an empty one, makes it a table of settings. It has the values of the rows that show
# a setting such as a port. Their box says edit when ticked, and else keep. The box of every other row says on or off, and so does
# its cell below the header Now, see tick_now. A row in $tick_blocked shows [-] and cannot be ticked. Set that before tick and empty it
# after, never put such a row in TICKED, and do not use it in a table of settings.
# With a value in $tick_list, set and emptied in the same way, it looks like a menu: the rows are in groups, with their state on the right
# and one help line below the row of the pointer. It scrolls when the window is too low. Each line of $tick_list is for one entry, in the
# same order, with a tab between these: the value, the group, the state, the color of the state and the help text. Rows of one group stand
# next to each other. A terminal without single keys shows ENTRIES as the table, with numbers.
tick_blocked=
tick_list=
tick() {
    save_begin
    [ -z "$back" ] || { answer=; return 0; }
    tick_on=" $2 "
    tick_settings=${7+1}
    tick_edits=" ${7-} "
    list_head=$5
    tick_values=${6:-$(printf '%s\n' "$3" | cut -d ' ' -f 1)}
    tick_count=$(printf '%s\n' "$3" | wc -l | tr -d ' ')
    # The boxes of a table of settings are 3 wider.
    tick_side=$((9 + ${tick_settings:+3}+0))
    choose_default=
    tick_texts=$3
    tick_ask=
    if can_ask; then
        # Without a count such as (1 of 5), as that can change. The kept answer has all rows too: with other rows it is another
        # question, and a new row then starts with its own default.
        back_name="tick: ${1%% (*}$back_about"
        tick_offered=
        for tick_name in $tick_values; do tick_is_blocked "$tick_name" || tick_offered="$tick_offered$tick_name "; done
        if back_replay && [ "${back_value#*|}" = "$tick_offered" ]; then
            tick_on=" ${back_value%%|*} "
        else
            tick_ask=1
            back_live
            if back_earlier || save_find; then
                tick_before "$tick_values" "$2"
                [ -z "$save_used" ] || find_problem "$4" "${tick_on# }"
                # Such as when an option of this run needs a row that was not ticked then.
                if [ -n "$save_used" ] && [ -n "$problem" ]; then
                    save_dropped "$problem"
                    tick_on=" $2 "
                fi
            fi
            # shellcheck disable=SC2086 # Without the spaces around it.
            debug "Choices for \"$1\": ${tick_offered% } (ticked at the start, if in the list: $(set -f; set -- $tick_on; echo "${*:-$none_text}"))"
        fi
    else
        not_asked "$1" "$2"
    fi
    while :; do
        if [ -n "$tick_ask" ]; then
            question_gap
            tick_back=
            tick_now
            if tick_start "$1" tick_rows; then
                tick_at=1
                tick_keys "$1" tick_rows
            else
                debug "The list gets numbers, as this terminal has no single keys or is too small for it."
                tick_numbers "$1"
            fi
            [ -z "$back" ] || { answer=; return 0; }
            [ -z "$tick_back" ] || continue
        fi
        answer=
        for tick_name in $tick_values; do
            case $tick_on in *" $tick_name "*) answer="$answer${answer:+ }$tick_name" ;; esac
        done
        find_problem "$4" "$answer"
        [ -n "$problem" ] || break
        can_ask || fail "$problem"
        tick_ask=1
        back_live
        error "$problem"
    done
    ! can_ask || back_keep "$answer|$tick_offered"
    ! can_ask || debug "Ticked, on or edit for \"$1\": ${answer:-$none_text}"
}

# Usage: tick_is_blocked ROW.
tick_is_blocked() {
    case " $tick_blocked " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

# Usage: tick_before VALUES TICKED. Sets $tick_on to the rows that were ticked in $back_value. A row that was not shown then starts as in
# TICKED, and one that is not in VALUES or in $tick_blocked is left out.
tick_before() {
    tick_on=' '
    for tick_name in $1; do
        ! tick_is_blocked "$tick_name" || continue
        # Ticked before, or only shown before, or new.
        case " ${back_value%%|*} : ${back_value#*|} : $2 " in
            *" $tick_name "*:*:*) tick_on="$tick_on$tick_name " ;;
            *:*" $tick_name "*:*) ;;
            *" $tick_name "*) tick_on="$tick_on$tick_name " ;;
        esac
    done
}

# Sets $tick_size to the rows and columns of the terminal, and $tick_width to the columns that a table can use.
tick_look() {
    tick_size=$(tty_size) || tick_size='0 0'
    tick_width=${tick_size#* }
    # Some terminals, such as serial ones, report a size of 0.
    [ "${tick_width:-0}" -gt 26 ] || tick_width=80
    # tick_keys sets this again. The list with numbers can be longer than the screen.
    tick_max=0
}

# What tick_restore must print, such as to show a hidden cursor again.
tick_undo=

# Lets the script read single keys, until tick_end. Returns 1 when this terminal cannot do that.
tick_raw() {
    case ${TERM:-dumb} in dumb|unknown) return 1 ;; esac
    # When the script ends before tick_end, also through a signal, state_end calls tick_restore. So the exit trap of the script stays.
    tick_tty=$(stty -g </dev/tty 2>/dev/null) || return 1
    # A read ends after a second without a key, so a signal never has to wait for one.
    stty -icanon -echo min 0 time 10 susp undef </dev/tty 2>/dev/null || { tick_restore; return 1; }
}

# Ends tick_raw.
tick_end() {
    tick_restore
    line_before=
}

# Reads one key into $tick_key. It is empty after a second without one.
tick_read() {
    # The x keeps a new line, which $() would drop. Without a key, only the x comes back.
    tick_key=$(dd bs=1 count=1 </dev/tty 2>/dev/null && echo x) || fail "The terminal was closed."
    tick_key=${tick_key%x}
}

# Usage: tick_start QUESTION ROWS. Gets the screen ready for tick_keys. Returns 1 when this terminal has no single keys, or is too
# small for the list with its question and its help lines. ROWS is as in tick_keys. A status line on the last row takes a row too.
tick_start() {
    tick_look
    # The rows that are not for the table: the empty line, the question, which can wrap, the help lines and the one of the cursor.
    tick_other=$(((${#1} + 3) / tick_width + 3 + $(tick_help "$2" | wc -l)))
    # In a step of setup-machine.sh, that script has its status line below this one.
    if [ -n "$status_pid" ] || { [ -n "${FEBKOSQ8_SETUP_STEPS:-}" ] && status_size; }; then tick_other=$((tick_other + 1)); fi
    # A list that scrolls only needs a few rows.
    if [ "$2" = tick_rows ] && [ -n "$tick_list" ]; then tick_needs=6; else tick_needs=$(table_fit "${choose_default:-0}" | wc -l); fi
    [ "${tick_size% *}" -eq 0 ] || [ "$tick_needs" -le $((${tick_size% *} - tick_other)) ] || return 1
    [ "${tick_size#* }" -eq 0 ] || [ "${tick_size#* }" -gt 26 ] || return 1
    tick_raw || return 1
    tick_undo=$(printf '\033[?25h')
    printf '\033[?25l' >/dev/tty
}

# Puts the terminal back as it was, with the cursor visible and without the help line of size_keys. It has a shell of its own, as bash
# keeps text that a closed terminal did not take, and would print it later in another place.
tick_restore() {
    (stty "$tick_tty" </dev/tty && printf '%s' "$tick_undo" >/dev/tty) 2>/dev/null || :
    tick_undo='' tick_tty=''
}

# Sets $tick_entries to the rows as they are now. In a table of settings, the column Now of an on/off row says Off when it is off. When it
# is on, that is On, or the value of the row if it has one.
tick_now() {
    tick_entries=$tick_texts
    [ -n "$tick_settings" ] || return 0
    # shellcheck disable=SC2086 # One word for each row.
    tick_entries=$(printf '%s\n' "$list_head" "$tick_texts" | awk -v names="$(printf '%s ' $tick_values)" -v on="$tick_on" -v edits="$tick_edits" -v none="$none_text" '
        NR == 1 {
            if (match($0, /  Now( +|$)/)) { start = RSTART + 2; wide = RLENGTH - 2 }
            split(names, name, " ")
            next
        }
        start && !index(edits, " " name[NR - 1] " ") {
            now = substr($0, start, wide)
            sub(/ +$/, "", now)
            if (!index(on, " " name[NR - 1] " ")) now = "Off"; else if (now == none) now = "On"
            $0 = sprintf("%-" (start - 1) "s%-" wide "s%s", substr($0, 1, start - 1), now, substr($0, start + wide))
        }
        { print }')
}

# Prints the rows: numbered when tick_at is 0, or else with a pointer at row tick_at.
tick_rows() {
    if [ -n "$tick_list" ] && [ "$tick_at" -gt 0 ]; then tick_list_rows; return 0; fi
    tick_now
    tick_n=0 tick_shade=
    # shellcheck disable=SC2086 # One word for each row.
    set -- $tick_values
    while IFS= read -r tick_text; do
        case $tick_text in
            '#'*) printf '%*s%s%s%s\n' $((tick_side - 1)) '' "$color_bold$color_magenta" "${tick_text#?}" "$color_off"; continue ;;
            +*) printf '%*s%s%s%s\n' $((tick_side - 1)) '' "$tick_shade" "${tick_text#?}" "${tick_shade:+$color_off}"; continue ;;
        esac
        tick_n=$((tick_n + 1))
        tick_name=$1
        shift
        tick_mark=' ' tick_gap='' tick_head='   ' tick_shade=
        if tick_is_blocked "$tick_name"; then tick_mark=- tick_shade=$color_dim; fi
        case ${tick_settings:-0}$tick_edits in
            0*) ;;
            *" $tick_name "*) tick_mark=keep ;;
            *) tick_mark=off tick_gap=' ' ;;
        esac
        case $tick_on in
            *" $tick_name "*)
                case $tick_mark in ' ') tick_mark=x ;; keep) tick_mark=edit ;; off) tick_mark=on tick_gap='  ' ;; esac
                tick_mark=$color_cyan$tick_mark$color_off ;;
        esac
        if [ "$tick_at" -eq 0 ]; then
            tick_head=$(printf '%3s' "$tick_n)")
        elif [ "$tick_at" -eq "$tick_n" ]; then
            tick_head="$color_cyan  >$color_off"
        fi
        printf '%s %s[%s]%s %s%s\n' "$tick_head" "$tick_shade" "$tick_mark" "$tick_gap" "${tick_text#?}" "${tick_shade:+$color_off}"
    done <<EOF
$(table_fit 0)
EOF
}

# Prints the rows of $tick_list, at most $tick_max lines of them. The states start in the same column, and end within 80 columns. No line is
# as wide as the window, so none wraps.
tick_list_rows() {
    printf '%s\n' "$tick_list" | awk -F '\t' -v at="$tick_at" -v on="$tick_on" -v blocked=" $tick_blocked " -v width="$tick_width" \
        -v max="$tick_max" -v head="$color_bold$color_magenta" -v dim="$color_dim" -v cyan="$color_cyan" -v pick="$color_pick" \
        -v off="$color_off" '
        function add(text) { line[++count] = text }
        function cut(text, wide) { return length(text) > wide ? substr(substr(text, 1, wide > 3 ? wide - 3 : 0) "...", 1, wide) : text }
        {
            value[NR] = $1; group[NR] = $2; state[NR] = $3; color[NR] = $4; help[NR] = $5
            if ($2 != group[NR - 1]) groups++
            if (length($1) > names) names = length($1)
            if (length($3) > states) states = length($3)
        }
        END {
            edge = (width > 80 ? 80 : width) - 1
            start = edge - states
            if (start < names + 10) start = names + 10
            # An empty line between the groups, when there is room for all of them.
            spaced = max < 1 || NR + 2 * groups <= max
            for (row = 1; row <= NR; row++) {
                if (group[row] != group[row - 1]) {
                    if (row > 1 && spaced) add("")
                    add("  " head cut(group[row], edge - 2) off)
                }
                stopped = index(blocked, " " value[row] " ")
                mark = stopped ? "-" : index(on, " " value[row] " ") ? "x" : " "
                shown = cut(state[row], edge - start)
                space = sprintf("%" (start - length(value[row]) - 8) "s", "")
                if (row == at) {
                    # Dim text is hard to read on the bar.
                    if (color[row] == dim) color[row] = ""
                    rest = pick == "" ? "" : sprintf("%" (edge - start - length(shown)) "s", "")
                    picked = count + 1
                    add(pick "  > [" mark "] " value[row] space color[row] shown rest off)
                    add("        " dim cut(help[row], width - 9) off)
                } else if (stopped) add(dim "    [-] " value[row] space shown off)
                else add("    [" (mark == "x" ? cyan mark off : mark) "] " value[row] space color[row] shown off)
            }
            first = 1
            last = count
            if (max > 0 && count > max) {
                if (max < 6) max = 6
                first = picked - int(max / 2)
                if (first > count - max + 1) first = count - max + 1
                if (first < 1) first = 1
                last = first + max - 1
                if (last > count) last = count
            }
            for (n = first; n <= last; n++) {
                if (n == first && first > 1) print "    " dim "... more above" off
                else if (n == last && last < count) print "    " dim "... more below" off
                else print line[n]
            }
        }'
}

# Usage: tick_flip ROW. Ticks the row, or unticks it.
tick_flip() {
    # shellcheck disable=SC2086 # One word for each row.
    tick_name=$(printf '%s\n' $tick_values | sed -n "${1}p")
    ! tick_is_blocked "$tick_name" || return 0
    case $tick_on in
        *" $tick_name "*) tick_on="${tick_on%%" $tick_name "*} ${tick_on#*" $tick_name "}" ;;
        *) tick_on="$tick_on$tick_name " ;;
    esac
}

# Ticks every row that can be ticked.
tick_all() {
    tick_on=' '
    for tick_name in $tick_values; do tick_is_blocked "$tick_name" || tick_on="$tick_on$tick_name "; done
}

# Usage: tick_help ROWS. Prints the help lines below the rows, cut to the width so that they never wrap.
tick_help() {
    help_back=
    [ -z "$back_key" ] || help_back='   [$] Back'
    if [ "$1" = choose_rows ]; then
        set -- "[Up/Down] Move   [Enter] Accept$help_back"
    elif [ -z "$tick_settings" ]; then
        set -- "[Up/Down] Move   [Space] Select   [Enter] Accept$help_back" '[A] Select all   [C] Clear all selection'
    else
        set -- "[Up/Down] Move   [Space] Switch   [Enter] Accept$help_back"
        [ "$tick_edits" = '  ' ] || set -- 'keep uses the value shown. edit asks for another one.' "$1"
    fi
    for tick_text in "$@"; do printf '%s%.*s%s\n' "$color_dim" "$tick_width" "$tick_text" "$color_off"; done
}

# Usage: tick_keys QUESTION ROWS. Call it after tick_start. Reads keys until Enter, and then puts the terminal back. ROWS is
# the function that prints the rows: tick_rows, or choose_rows for a list where row tick_at is the answer. With a way back, $ ends
# it too, and sets $tick_back.
tick_keys() {
    tick_esc=$(printf '\033') tick_cr=$(printf '\r') tick_eot=$(printf '\004')
    tick_seq=
    choose_typed=
    question_text "$1" >/dev/tty
    tick_up=
    while :; do
        # The window can have another size now, and the table then another number of lines.
        tick_look
        tick_max=$((${tick_size% *} - tick_other))
        [ "${tick_size% *}" -eq 0 ] || [ "$tick_max" -gt 0 ] || tick_max=1
        # Up to the first line, and take the old lines out. What is below them stays. A window that got narrower has wrapped them.
        if [ -n "$tick_up" ]; then
            [ "$tick_width" -ge "$tick_drawn" ] || tick_lines=$(printf '%s\n' "$tick_screen" | sed "s/$tick_esc\[[0-9;]*m//g" |
                awk -v width="$tick_width" '{ sum += length($0) > width ? int((length($0) - 1) / width) + 1 : 1 } END { print sum }')
            tick_up=$(printf '\033[%sA\r\033[%sM' "$tick_lines" "$tick_lines")
        fi
        # In one go, as a status line can be drawn at the same time.
        tick_screen=$("$2"; tick_help "$2")
        printf '%s%s\n' "$tick_up" "$tick_screen" >/dev/tty
        tick_up=1
        tick_drawn=$tick_width
        tick_lines=$(printf '%s\n' "$tick_screen" | wc -l | tr -d ' ')
        while :; do
            tick_read
            tick_seq=${tick_key:+$tick_seq$tick_key}
            case $2:$tick_seq in
                # Part of an arrow key. The rest follows.
                *:"$tick_esc"|*:"${tick_esc}["|*:"${tick_esc}O") continue ;;
                *:"${tick_esc}[A"|*:"${tick_esc}OA") choose_typed=; tick_at=$((tick_at > 1 ? tick_at - 1 : tick_count)) ;;
                *:"${tick_esc}[B"|*:"${tick_esc}OB") choose_typed=; tick_at=$((tick_at < tick_count ? tick_at + 1 : 1)) ;;
                'tick_rows: ') tick_flip "$tick_at" ;;
                tick_rows:[Aa]) [ -n "$tick_settings" ] || tick_all ;;
                tick_rows:[Cc]) [ -n "$tick_settings" ] || tick_on=' ' ;;
                choose_rows:[0-9]) choose_jump "$tick_seq" ;;
                *:"$tick_cr"|*:'
') tick_end; return 0 ;;
                *:'$')
                    [ -n "$back_key" ] || { tick_seq=; continue; }
                    tick_end
                    tick_back=1
                    back_go
                    return 0 ;;
                *:"$tick_eot") fail "The terminal sent no more input." ;;
                *) tick_seq=; continue ;;
            esac
            tick_seq=
            break
        done
    done
}

check_tick_numbers() {
    case $1 in
        [Aa][Ll][Ll]|[Nn][Oo][Nn][Ee]|'<none>') [ -n "$tick_settings" ] || return 0 ;;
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
    tick_words=', or all or none'
    [ -z "$tick_settings" ] || tick_words=
    printf "Enter numbers from 1 to '%s', separated by spaces%s, not '%s'.\n" "$tick_count" "$tick_words" "$1"
}

# The same list for a terminal without single keys. Typed numbers tick and untick, all ticks every row and none clears them.
# A table of settings has no all and none.
tick_numbers() {
    tick_at=0
    tick_look
    tick_how='Numbers to tick or untick, or all or none. Enter accepts'
    [ -z "$tick_settings" ] || tick_how='Numbers of the rows to switch. Enter accepts'
    while :; do
        question_gap
        tick_rows
        ask_line "$1. $tick_how" '' check_tick_numbers
        [ -z "$back" ] || return 0
        case $answer in
            '') return 0 ;;
            [Aa]*) tick_all ;;
            [Nn]*|'<none>') tick_on=' ' ;;
            *) for tick_n in $answer; do tick_flip "$tick_n"; done ;;
        esac
    done
}

# For a list where every answer is fine.
check_anything() {
    :
}

# The full name field of an account. A comma starts the next field of it, and chfn refuses a =.
check_full_name() {
    ! has_control "$1" || { echo "A full name cannot have line breaks or other control characters."; return 0; }
    case $1 in *[:,=]*) printf "Not a full name that an account can hold: '%s'. It cannot have a colon, a comma or an equals sign.\n" "$1" ;; esac
}

# Usage: in_range NUMBER MIN MAX.
in_range() {
    case $1 in ''|0?*|*[!0-9]*|??????????*) return 1 ;; esac
    [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

# Four numbers from 0 to 255 with no zero in front, as in RFC 3986, section 3.2.2.
is_ipv4() {
    printf '%s\n' "$1" | grep -Eq '^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$'
}

# Eight groups of up to four hex digits, or fewer with one :: in them.
# shortcut: refuses the form that ends in an IPv4 address, such as ::ffff:1.2.3.4. Add it if someone needs it.
is_ipv6() {
    printf '%s\n' "$1" | awk -F: '
        /[^0-9A-Fa-f:]/ || /:::/ || /::.*::/ || /^:[^:]/ || /[^:]:$/ { exit 1 }
        {
            for (i = 1; i <= NF; i++) { if (length($i) > 4) exit 1; if ($i != "") groups++ }
            exit !(/::/ ? groups <= 7 : groups == 8)
        }'
}

# An address, a slash and the bits, such as 192.168.1.0/24.
is_range() {
    case $1 in */*) ;; *) return 1 ;; esac
    if is_ipv4 "${1%/*}"; then in_range "${1##*/}" 0 32; else is_ipv6 "${1%/*}" && in_range "${1##*/}" 0 128; fi
}

check_addresses() {
    set -f
    for address in $1; do
        if is_ipv4 "$address" || is_ipv6 "$address" || is_range "$address"; then continue; fi
        printf "Not an address or range: '%s'. Use one such as 192.168.1.5 or 192.168.1.0/24.\n" "$address"
        return 0
    done
}

# Usage: check_ports PORT,PORT. TCP, or UDP with /udp behind the number.
check_ports() {
    # The extra comma keeps an empty last entry, so that it is refused too.
    ports="$1,"
    set -f
    IFS=,
    for port in $ports; do
        in_range "${port%/udp}" 1 65535 && continue
        printf "Not a port: '%s'. Use numbers from 1 to 65535, separated by commas, with /udp behind a number for UDP.\n" "$port"
        return 0
    done
}

check_time() {
    [ -z "$1" ] || printf '%s\n' "$1" | grep -Eq '^([01][0-9]|2[0-3]):[0-5][0-9]$' ||
        printf "Not a time: '%s'. Use <hour>:<minute>, for example 03:30.\n" "$1"
}

check_version() {
    printf '%s\n' "$1" | grep -Eq '^(lts/(\*|[a-z]+)|node|v?[0-9]+(\.[0-9]+){0,2})$' ||
        printf "Not a Node.js version: '%s'. Use a number such as 26, or lts/* for the newest long-term version.\n" "$1"
}

home_of() {
    getent passwd "$1" | cut -d: -f6
}

# Lists the users that people log in with.
login_users() {
    getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 { print $1 }'
}

# Reads user names, one per line, and prints rows for table_rows 'User|ID|Home'.
user_rows() {
    while read -r name; do getent passwd "$name" | awk -F: '{ print $1 "\t" $3 "\t" $6 }'; done
}

# Usage: key_lines FILE... Prints the lines with an SSH key that opens a normal login, as they are. A file can be missing.
# Cloud images give root keys that only run a command, such as one that says to use another user. Those are left out.
# So is a key with an end date (expiry-time), as it stops working one day or has already, and ssh-dss, which SSH no longer takes.
key_lines() {
    for key_lines_file in "$@"; do
        [ ! -f "$key_lines_file" ] || awk '
            {
                line = $0
                # A quoted value of an option can have spaces, or text that looks like a key or another option.
                gsub(/\\"/, "", line)
                gsub(/"[^"]*"/, "\"\"", line)
                split(line, word)
                at = word[1] ~ /^(ssh-|ecdsa-|sk-)/ ? 1 : 2
            }
            word[at] ~ /^(ssh-|ecdsa-|sk-)/ && word[at] !~ /^ssh-dss/ && word[at + 1] ~ /^AAAA/ && (at == 1 || word[1] !~ /^#/) &&
                (at == 1 || tolower(word[1]) !~ /(^|,)(command|expiry-time)=/)' "$key_lines_file" || :
    done
}

# Usage: login_key_lines USER. The same for both files that SSH reads the keys of USER from. Exit code 0, also when there is none.
login_key_lines() {
    login_key_home=$(home_of "$1")
    key_lines "$login_key_home/.ssh/authorized_keys" "$login_key_home/.ssh/authorized_keys2"
}

# Lists the users who have an SSH key that opens a normal login.
key_users() {
    getent passwd | cut -d: -f1 | while read -r name; do [ -z "$(login_key_lines "$name")" ] || printf '%s\n' "$name"; done
}

# Prints the program that starts this desktop, or nothing for a desktop that remote-desktop.sh does not know.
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

# Sets $desktops_found to the desktops of this machine that xRDP can open, one per line. $no_desktop is the reason when there is none.
no_desktop='no desktop was found that xRDP can open. Install xfce or kde first. GNOME works up to version 48.'
find_desktops() {
    desktops_found=
    debug "Programs looked for: 'xfce4-session', 'gnome-session' and 'startplasma-x11'."
    for desktop_name in xfce gnome kde; do
        if [ "$desktop_name" = gnome ] && gnome_too_new; then
            debug "GNOME is left out, as xRDP cannot open version '$gnome_version'."
            continue
        fi
        ! command -v "$(desktop_session "$desktop_name")" >/dev/null 2>&1 || desktops_found="$desktops_found${desktops_found:+$back_nl}$desktop_name"
    done
}

# Usage: data_folders STEP HOME. Prints the folders with data that the program of STEP leaves here, one per line. HOME is the home folder of
# the user who has the program.
data_folders() {
    data_home=$2
    case $1 in
        docker) set -- /var/lib/docker ;;
        tailscale) set -- /var/lib/tailscale ;;
        cloudflared)
            set -- /etc/cloudflared "$(home_of root)/.cloudflared"
            [ -z "${SUDO_USER:-}" ] || [ "$SUDO_USER" = root ] || set -- "$@" "$(home_of "$SUDO_USER")/.cloudflared" ;;
        node) set -- "$data_home/.local/share/pnpm" ;;
        vscode-tunnel)
            # vscode-tunnel.sh never runs as root. setup-machine.sh does, and it runs that script without this variable.
            [ "$(id -u)" -ne 0 ] || VSCODE_CLI_DATA_DIR=
            set -- "${VSCODE_CLI_DATA_DIR:-$data_home/.vscode/cli}" ;;
        *) return 0 ;;
    esac
    for data_folder in "$@"; do
        [ ! -e "$data_folder" ] || printf '%s\n' "$data_folder"
    done
}

# Usage: ask_delete_data STEP HOME. Asks if the data of the program of STEP stays when that is uninstalled, and sets $delete_data to 1 when it
# must go, or to 0. Without data here there is no question.
ask_delete_data() {
    delete_data=0
    data_here=$(data_folders "$1" "$2" | paste -sd ' ' -)
    debug "Data of '$1' on this machine: $(quoted "$data_here")."
    [ -n "$data_here" ] || return 0
    case $1 in
        docker) data_text="the images, containers and volumes of Docker and its containerd? A no deletes them for good, and a volume can hold a database" ;;
        tailscale) data_text="the sign-in of Tailscale on this device? A no deletes it, and a later install must sign in again" ;;
        cloudflared) data_text="the sign-in and the tunnel settings of cloudflared? A no deletes them for good" ;;
        node) data_text="the packages of pnpm in '$data_here'? A no deletes them, and pnpm too if it is in there" ;;
        vscode-tunnel) data_text="the settings of VS Code Tunnel in '$data_here'? A no deletes them" ;;
    esac
    ask_yes "Keep $data_text" y
    delete_data=$((1 - answer))
}

# Lists the network interfaces and their addresses, without the ones of containers and virtual machines.
interfaces_list() {
    ip -br addr show | awk '{ sub(/@.*/, "", $1) } $1 != "lo" && $1 !~ /^(veth|fwbr|fwpr|fwln|tap[0-9]+i)/ { print }'
}

# The same, as rows for table_rows 'Interface|State|Addresses'.
interface_rows() {
    interfaces_list | awk '{ row = $1 "\t" $2 "\t"; $1 = $2 = ""; sub(/^ +/, ""); print row $0 }'
}

# The loader checks this last line, so a file that was cut off is never used.
# <--Febkosq8 questions.sh - end-->
