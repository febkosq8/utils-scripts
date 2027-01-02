#!/bin/bash
# The fake system of a case, and the ways to run a script in it. tests/lib/run.py loads this after fakes.sh.
#
# Each part has one folder, $test_folder:
#   root/       stands for / of the machine: root/etc, root/home/me and so on
#   scripts/    copies of the real scripts that use root/ in place of /
#   bin/        the fakes that the case makes itself. They come before the shared ones
#   calls       every call of a fake that changes the system, one per line
#   flag.NAME   tells a fake to behave differently, such as flag.firewall-on. See fakes.sh and tests/fakes
#   runs/NAME/  what one run left: output, exit_code, calls, state_file, and for the container script note and note-first

test_folder=$(mktemp -d "$STORE/test.XXXXXX")
test_folder=$(cd "$test_folder" && pwd -P)
trap 'rm -rf "$test_folder"' EXIT
export TEST_FOLDER=$test_folder  # For the fakes, which are programs of their own.
runs=$test_folder/runs
fake_folder=$test_folder/bin
state_folder="$test_folder/root/home/root/.local/state/febkosq8-utils-scripts"
unset SUDO_USER

cp "$STORE/hostkey" "$STORE/hostkey.pub" "$test_folder/"
public_key=$(cat "$test_folder/hostkey.pub")

# For grep -E: the time in a state-file name and in a log line, and how a script prints the time that something took. On a slow
# computer that is over a minute.
file_name_pattern='[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4}_[0-9]{2}-[0-9]{2}-[0-9]{2}_UTC'
time_pattern='[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC'
time_spent='([0-9]+m )?[0-9]+s'
# The time in the log lines and the files of every run.
script_time='25-Dec-2026 12:00:00 UTC'
escape=$(printf '\033')

# The options that proxmox-container.sh needs in every run, and some for the extra steps.
required_options="--user me --add-file-public-ssh-keys $test_folder/hostkey.pub"
docker_node_git_options="--docker --node --git-name A --git-email a@b.c"

edit_in_place() {
    if [ "$is_bsd" = 1 ]; then "$real_sed" -i '' "$@"; else "$real_sed" -i "$@"; fi
}

# Usage: make_older FILE COPY. Gives FILE an old version and an old time of the last sync, and saves it as COPY, for only_time_moved.
make_older() {
    edit_in_place -e 's/\( Managed by fus: .* @ v\).*/\10.0.1/' -e 's/ Last sync: .*/ Last sync: 01-Jan-2026 00:00:00 UTC/' "$1"
    cp "$1" "$2"
}

# The copies hold this part's own temp path, so they are made once per part, not per case.
# Starting programs is what takes the time in a test run, so the copies run the most used fakes, and the clock time in front of each
# log line, as shell functions. git.sh runs the way it is.
copy_scripts() {
    mkdir -p "$test_folder/scripts/shared"
    {
        echo 'date() { if [ "$*" = "-u +%d-%b-%Y %H:%M:%S UTC" ]; then echo "'"$script_time"'"; else command date "$@"; fi; }'
        echo 'as_function() {'
        echo '    fake_file=$TEST_FOLDER/bin/$1.fake'
        echo '    [ -f "$fake_file" ] || fake_file=$STORE/$2/$1.fake'
        echo '    shift 2; set +eu; . "$fake_file"'
        echo '}'
        for command_name in id getent curl ip systemctl; do
            echo "$command_name() ( as_function $command_name bin \"\$@\" )"
        done
        [ "$is_bsd" = 0 ] || printf '%s\n' 'sed() ( as_function sed bin "$@" )' 'mktemp() ( as_function mktemp bin "$@" )'
        for command_name in pct pvesh pvesm pveam; do
            echo "$command_name() ( as_function $command_name bin-proxmox \"\$@\" )"
        done
    } > "$test_folder/scripts/functions"
    (
        cd "$SETUP_FOLDER" || exit 1
        cp ./*.sh proxmox/*.sh ../ssh/*.sh "$test_folder/scripts/"
        cp shared/*.sh "$test_folder/scripts/shared/"
    )
    edit_in_place -E -e "s#(^|[^A-Za-z.])/(etc|run|usr/share|var/lib|sys/kernel)/#\1$test_folder/root/\2/#g" \
        -e "s#mkdir -p /run#mkdir -p $test_folder/root/run#" "$test_folder/scripts"/*.sh "$test_folder/scripts/shared"/*.sh
    scripts_with_functions=()
    for script_path in "$test_folder/scripts"/*.sh; do
        [ "${script_path##*/}" = git.sh ] || scripts_with_functions+=("$script_path")
    done
    edit_in_place 's#^set -eu$#set -eu; . "$TEST_FOLDER/scripts/functions"#' "${scripts_with_functions[@]}"
}
copy_scripts

# Starts a case with a fresh Ubuntu. The users me and ubuntu have SSH keys, me the one in $public_key.
reset_system() {
    run_count=
    rm -rf "${test_folder:?}/root" "$test_folder/bin" "$test_folder/xdg" "$runs" "$test_folder"/flag.* "$test_folder"/note* \
        "$test_folder/umasks"
    mkdir -p "$test_folder/bin" "$runs" "$test_folder/root/run" "$test_folder"/root/home/{me,ubuntu}/.ssh \
        "$test_folder"/root/etc/{ssh/sshd_config.d,apt/apt.conf.d,systemd/system,sudoers.d,fail2ban/jail.d,sysctl.d,pam.d}
    # Only the fakes and $real_tools, so a command with no fake is "not found" and never the real one.
    command_path=$test_folder/bin:$STORE/bin:$STORE/tools
    : > "$test_folder/calls"
    printf 'Include %s/root/etc/ssh/sshd_config.d/*.conf\nHostKey %s\nUsePAM yes\nX11Forwarding yes\n' \
        "$test_folder" "$test_folder/hostkey" > "$test_folder/root/etc/ssh/sshd_config"
    printf 'PasswordAuthentication yes\n' > "$test_folder/root/etc/ssh/sshd_config.d/50-cloud-init.conf"
    echo 'ID=ubuntu' > "$test_folder/root/etc/os-release"
    printf '%s\n' "$public_key" > "$test_folder/root/home/me/.ssh/authorized_keys"
    printf '%s\nssh-rsa AAAAother x\n' "$public_key" > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
    # What the fake curl gives for the keys of this repository.
    printf '%s\n' "$public_key" > "$test_folder/keys"
}

# ---- Run a script ----

# Tells run.py what runs now, as it stops a script that takes too long.
report_run() {
    local command_line="$*"
    echo "run ${command_line//$'\n'/ }" > "$REPORT_PIPE"
}

# Usage: run_to_file OUTPUT_FILE SCRIPT [OPTION...]. Sets $exit_code.
run_to_file() {
    local output_file=$1 script=$2
    shift 2
    report_run "$script" "$@"
    PATH="$command_path" HOME="$test_folder/root/home/me" XDG_STATE_HOME="$test_folder/xdg" \
        dash "$test_folder/scripts/$script" "$@" >"$output_file" 2>&1 </dev/null
    exit_code=$?
}

# Usage: answer_to_file OUTPUT_FILE SCRIPT ANSWERS [OPTION...]. The same inside a real terminal, see ptyrun.py for the answers.
# It fails if a question comes before the start block. There is no color, unless NO_COLOR= is in front of the call. With LIKE_SUDO=1 in
# front, the script starts as sudo starts it, which only works on Linux.
answer_to_file() {
    local output_file=$1 script=$2 answers=$3
    shift 3
    report_run "$script" "$@"
    PATH="$command_path" HOME="$test_folder/root/home/me" XDG_STATE_HOME="$test_folder/xdg" NO_COLOR="${NO_COLOR-1}" \
        "$real_python" "$TESTS_FOLDER/lib/ptyrun.py" "$test_folder/scripts/$script" "$output_file" "$answers" "$@"
    exit_code=$?
}

# Usage: run_script RUN SCRIPT [OPTION...]. Runs a script and keeps what it left in $runs/RUN, for the checks. RUN is a name such as
# first or with-bad-port. No two runs of a case have the same one. $test_folder/calls starts empty, so each run has only its own.
run_script() {
    start_run "$1" "$2"
    run_to_file "$run_folder/output" "${@:2}"
    end_run
}

# Usage: answer_script RUN SCRIPT ANSWERS [OPTION...]. The same on a terminal, with one answer per question.
# output has no carriage returns, no status line and no spinner. output.raw has everything.
answer_script() {
    start_run "$1" "$2"
    answer_to_file "$run_folder/output" "${@:2}"
    tr -d '\r' < "$run_folder/output" > "$run_folder/clean-output"
    mv "$run_folder/clean-output" "$run_folder/output"
    end_run
}

# Usage: start_run RUN SCRIPT.
start_run() {
    run_folder=$runs/$1
    mkdir "$run_folder" || { echo "The run name '$1' is used twice, or reset_system was not called."; exit 1; }
    : > "$test_folder/calls"
    keep_state_files "$2"
}

end_run() {
    local state_file file_name
    echo "$exit_code" > "$run_folder/exit_code"
    for file_name in calls note note-first; do
        [ ! -f "$test_folder/$file_name" ] || cp "$test_folder/$file_name" "$run_folder/$file_name"
    done
    state_file=$(sed -n 's/^State file : //p' "$run_folder/output" | head -1)
    [ ! -f "$state_file" ] || cp -p "$state_file" "$run_folder/state_file"
}

# Usage: keep_state_files SCRIPT. A script waits for the next second when its state-file name is taken, so a rerun first puts the files of
# the runs before it under another name.
keep_state_files() {
    local file
    if [ -n "$run_count" ]; then
        for file in "$state_folder"/[0-9]*_UTC-"${1%.sh}".log; do
            [ ! -f "$file" ] || mv "$file" "$state_folder/run$run_count-${file##*/}"
        done
    fi
    run_count=$((run_count + 1))
}

# ---- Test a function without a full run ----

# Usage: run_function RUN SCRIPT 'COMMANDS'. Loads a script without starting it, and then runs COMMANDS, which call its functions. SCRIPT
# is a file such as firewall.sh, or a shared one such as shared/questions.sh, which has common.sh loaded before it. A script has all
# shared files loaded. COMMANDS set the variables that the function reads. As in the script, a command that fails ends the run.
# There is no state file, and a function that asks takes its default.
run_function() {
    start_run "$1" function.sh
    write_function_script "$2" "defaults=1" "$3"
    run_to_file "$run_folder/output" function.sh
    end_run
}

# Usage: answer_function RUN SCRIPT ANSWERS 'COMMANDS'. The same on a terminal, so the function can ask.
answer_function() {
    start_run "$1" function.sh
    write_function_script "$2" "defaults=0; printf '\nState file : none\n'" "$4"
    answer_to_file "$run_folder/output" function.sh "$3"
    tr -d '\r' < "$run_folder/output" > "$run_folder/clean-output"
    mv "$run_folder/clean-output" "$run_folder/output"
    end_run
}

# Usage: write_function_script SCRIPT PREPARE COMMANDS. Every script ends with the line that starts main, and that one is left out.
write_function_script() {
    local scripts=$test_folder/scripts shared_files="common questions keys gpg" file
    {
        case $1 in
            shared/*)
                echo 'set -eu; . "$TEST_FOLDER/scripts/functions"; state_script=function'
                sed -n '/^utc_time()/,/^}/p' "$scripts/firewall.sh"
                shared_files=common
                [ "$1" = shared/common.sh ] || shared_files="common $(basename "$1" .sh)"
                ;;
            *)
                [ "$(tail -1 "$scripts/$1")" = 'main "$@"' ] || echo "echo 'The last line of $1 does not start main.'; exit 1"
                sed '$d' "$scripts/$1"
                ;;
        esac
        echo 'load_t0=$(date +%s)'
        for file in $shared_files; do echo ". \"\$TEST_FOLDER/scripts/shared/$file.sh\""; done
        printf '%s\n' "$2" "$3"
    } > "$scripts/function.sh"
}

# ---- Look at the result ----

# File mode as four digits, such as 0700 or 1777. BSD stat and GNU stat use different flags.
file_mode() {
    if [ "$is_bsd" = 1 ]; then stat -f %Mp%Lp "$1"; else stat -c %04a "$1"; fi
}

# Usage: state_stamp_at SECONDS. A time in the form of a state-file name, for a time given in seconds since the epoch.
state_stamp_at() {
    if [ "$is_bsd" = 1 ]; then
        LC_ALL=C date -u -r "$1" +%d-%b-%Y_%H-%M-%S_UTC
    else
        LC_ALL=C date -u -d "@$1" +%d-%b-%Y_%H-%M-%S_UTC
    fi
}

# Usage: version_of FILE. A script has its version in a variable, a shared file in a comment.
version_of() {
    sed -n "s/^version='\(.*\)'$/\1/p; s/^# Version: //p" "$test_folder/scripts/$1"
}

# Usage: newest_state_file FOLDER SCRIPT, with SCRIPT without .sh.
newest_state_file() {
    ls -t "$1"/[0-9]*_UTC-"$2".log 2>/dev/null | head -1
}

# Usage: count_state_files FOLDER SCRIPT. Only the files with a full UTC time in the name count.
count_state_files() {
    ls "$1" 2>/dev/null | grep -Ec "^$file_name_pattern-$2\.log$"
}

# Usage: plant_link PATH. A link to a file that no script may touch.
plant_link() {
    ln -s "$test_folder/victim" "$1"
}

# ---- The note of a container ----

# Usage: note_options [RUN]. Runs the command in the note with a fake curl and sh, and prints each option on its own line, as <OPTION>.
note_options() {
    local note_file=${1:+$runs/$1/note}
    sed -n '/^```sh$/,/^```$/p' "${note_file:-$test_folder/note}" | sed '1d;$d' > "$test_folder/note.sh"
    (
        curl() { :; }
        sh() { shift 2; printf '<%s>\n' "$@"; }
        . "$test_folder/note.sh"
    )
}

# Usage: note_rows [RUN]. Prints the table rows of the note, as "Name: value".
note_rows() {
    local note_file=${1:+$runs/$1/note}
    sed -n 's/<wbr>//g; s#^<tr><td[^>]*>\(.*\)</td><td>\(.*\)</td></tr>$#\1: \2#p' "${note_file:-$test_folder/note}"
}
