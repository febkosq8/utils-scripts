#!/bin/bash
# The checks of a case, and how it reports to tests/lib/run.py. Loaded after helpers.sh.
#
# A case in tests/cases looks like this. It passes when all its checks do, and its log shows the text of each check as what was expected.
# It also fails when bash reports an error in the case, such as a command that does not exist, and when a run on a terminal hangs or does
# not ask for every answer. run.py finds those in the log of the part, see new_faults there.
#
#   #@ firewall
#   reset_system
#   test_case "firewall: a port that is not a number is refused"
#   run_script bad-port firewall.sh --firewall-allow-ports abc
#   check bad-port "exit code 1" has_exit_code 1
#   check bad-port "an error that names the port" shows "ERROR.*Not a port: 'abc'"
#   check bad-port "UFW is not called" not called_like "^ufw"

case_name=

# Usage: test_case "NAME". Starts a case. It ends where the next one starts, or at the end of the block.
test_case() {
    finish_case
    case_name=$1
    case_texts=
    case_runs=
    rm -f "$test_folder/not-met" "$test_folder/not-met-output"
    echo "case $case_name" > "$REPORT_PIPE"
}

# Usage: check RUN "TEXT" COMMAND... Passes when COMMAND does. TEXT says what must be true. Each check has a text of its own, so a failure
# says which one it was, and it shows the output of RUN. For a check that is about no run, RUN is none.
check() {
    local run_name=$1 text=$2 command_output
    shift 2
    [ -n "$case_name" ] || { echo "The check '$text' comes before test_case."; exit 1; }
    case_texts="$case_texts${case_texts:+; }$text"
    run_folder=$runs/$run_name
    if [ "$run_name" != none ] && [ ! -d "$run_folder" ]; then
        command_output="There is no run '$run_name'."
    elif command_output=$("$@" 2>&1); then
        # Goes to the log of the part, where run.py looks for what bash could not run.
        [ -z "$command_output" ] || printf '%s\n' "$command_output"
        return 0
    fi
    {
        printf 'Not met: %s\n' "$text"
        printf '    Checked: %s\n' "$*"
        [ -z "$command_output" ] || printf '%s\n' "$command_output" | sed 's/^/    /'
    } >> "$test_folder/not-met"
    # The output of a run is there once, also when several of its checks fail.
    case " $case_runs " in *" $run_name "*) return 0 ;; esac
    case_runs="$case_runs $run_name"
    [ ! -f "$run_folder/output" ] || {
        printf -- "--- Run '%s', exit code %s ---\n" "$run_name" "$(cat "$run_folder/exit_code")"
        cat "$run_folder/output"
    } >> "$test_folder/not-met-output"
}

# Usage: report_case NAME EXPECTED [DETAIL_FILE]. A case with a file with details has failed.
report_case() {
    printf 'expect %s\n' "${2//$'\n'/ }" > "$REPORT_PIPE"
    if [ $# -lt 3 ]; then printf 'pass %s\n' "$1" > "$REPORT_PIPE"; else printf 'fail %s %s\n' "$3" "$1" > "$REPORT_PIPE"; fi
}

finish_case() {
    [ -n "$case_name" ] || return 0
    [ -n "$case_texts" ] || echo 'Not met: the case has no check' > "$test_folder/not-met"
    if [ -f "$test_folder/not-met" ]; then
        touch "$test_folder/not-met-output"
        report_failure "$case_name" "$case_texts" "$test_folder/not-met" "$test_folder/not-met-output"
    else
        report_case "$case_name" "$case_texts"
    fi
    case_name=
}

# Usage: report_failure NAME EXPECTED NOT_MET_FILE OUTPUT_FILE. GitHub shows only the start of the details without a login, so what
# ptyrun.py says at the end of an output comes first.
report_failure() {
    local detail_file
    detail_file=$(mktemp "$REPORT_PIPE.failed.XXXXXX")
    {
        cat "$3"
        grep -a -e '^TTY CHANGED' -e '^TIMEOUT' "$4"
        echo Output:
        cat "$4"
    } > "$detail_file" 2>&1
    report_case "$1" "$2" "$detail_file"
}

# ---- What a check can look at. All of these are about the run of the check ----

# Usage: not COMMAND... Only exit code 1 is a no. A higher one means that COMMAND could not look, as with a file that is not there.
not() {
    "$@"
    [ $? = 1 ]
}

has_exit_code() {
    equals "$1" "$(cat "$run_folder/exit_code")"
}

# Usage: shows PATTERN. The output has a line that matches, for grep.
shows() {
    grep -q -e "$1" "$run_folder/output"
}

# Usage: last_line_shows PATTERN. The last line of the output matches, for grep -E.
last_line_shows() {
    tail -1 "$run_folder/output" | grep -Eq -e "$1"
}

# Usage: screen_drew PATTERN. A run on a terminal drew this, for grep -E, with the status line and all codes.
screen_drew() {
    grep -Eq -e "$1" "$run_folder/output.raw"
}

# Usage: shows_times COUNT PATTERN. The output has exactly this many lines that match.
shows_times() {
    equals "$1" "$(grep -c -e "$2" "$run_folder/output")"
}

# Usage: called LINE. A fake was called with exactly this command line.
called() {
    grep -qxF -e "$1" "$run_folder/calls"
}

# Usage: called_like PATTERN. The same for a call that matches, for grep.
called_like() {
    grep -q -e "$1" "$run_folder/calls"
}

# Usage: called_before LINE LATER_LINE.
called_before() {
    called "$1" && called "$2" &&
        [ "$(grep -nxF -e "$1" "$run_folder/calls" | head -1 | cut -d: -f1)" -lt \
            "$(grep -nxF -e "$2" "$run_folder/calls" | head -1 | cut -d: -f1)" ]
}

# Usage: state_file_has PATTERN.
state_file_has() {
    grep -q -e "$1" "$run_folder/state_file"
}

# Usage: file_has FILE PATTERN. For a file on the fake system. It is as it is now, so check it before the next run.
file_has() {
    grep -q -e "$2" "$1"
}

# Usage: without_version FILE. Prints FILE with <version> for the version in each line of ours that has one.
without_version() {
    sed -E 's/( Managed by fus: .* @ v)[0-9]+\.[0-9]+\.[0-9]+$/\1<version>/' "$1"
}

# Usage: only_time_moved FILE OLD. OLD is the copy that make_older left, so FILE has the version and the time of now, and is the same in
# all else.
only_time_moved() {
    not file_has "$1" " @ v0\.0\.1$" &&
        equals "$(without_version "$2" | sed "s/ Last sync: .*/ Last sync: $script_time/")" "$(without_version "$1")"
}

# Usage: has_header FILE NAME [COMMENT]. FILE has the lines of fus_header for NAME, each once. COMMENT is # by default.
has_header() {
    has_top_lines "$1" "$2" "to this file" "${3:-#}"
}

# Usage: has_marks FILE NAME. FILE has the lines of fus_start and fus_end for NAME, each once.
has_marks() {
    has_top_lines "$1" "$2 - start" "between the start and end line" "#" && equals 1 "$(grep -cxF -e "# fus: $2 - end" "$1")"
}

# Usage: has_top_lines FILE FIRST WHERE COMMENT.
has_top_lines() {
    equals "$4 fus: $2
$4 Managed by fus: https://github.com/febkosq8/utils-scripts @ v<version>
$4 Manual changes $3 will be lost at the next sync run.
$4 Last sync: $script_time" "$(without_version "$1" | grep -A 3 -xF -e "$4 fus: $2")"
}

# Usage: equals WANTED GOT. Both can be several lines. A failure shows the lines that differ.
equals() {
    [ "$1" = "$2" ] || { diff <(printf '%s\n' "$1") <(printf '%s\n' "$2") | sed -n 's/^</Wanted:/p; s/^>/Got:/p'; return 1; }
}

# Usage: shown_nowhere FILE PATH... No line of FILE is in these files and folders. A path that is not there fails, and so does an
# empty FILE.
shown_nowhere() {
    [ -s "$1" ] && not grep -rlFf "$1" "${@:2}"
}

# Usage: has_note_row "NAME: VALUE". The table in the note of the container has exactly this row.
has_note_row() {
    note_rows "${run_folder##*/}" | grep -qxF -e "$1"
}

# ---- The loop of a part ----

# Asks run.py for a file with a block, runs it, and goes on until there is none. Each block has a shell of its own, so it cannot use what
# another one set.
run_blocks() {
    local block_file
    while echo next > "$REPORT_PIPE"; IFS= read -r block_file < "$REPORT_PIPE.next"; [ -n "$block_file" ]; do
        (
            . "$block_file"
            finish_case
            echo block-done > "$REPORT_PIPE"
        )
    done
    echo end > "$REPORT_PIPE"
}
