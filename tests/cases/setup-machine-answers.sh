#!/bin/bash
# Test cases: the ticks of the last run as the defaults of setup-machine.sh. Run them with tests/run.sh --file setup-machine-answers.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name" line
# that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.

answers_file=$test_folder/root/home/me/.local/state/febkosq8-utils-scripts/setup-machine-answers.txt
tab_character=$'\t'

# Every download of a step is a script that only writes down its name.
fake_quick_steps() {
    # The sh of macOS is an old bash. The other tests use dash too.
    fake sh 'exec dash "$@"'
    fake curl '
        case "$*" in */common.sh*|*/questions.sh*) . "$STORE/bin/curl.fake"; exit ;; esac
        while [ "$1" != -o ]; do shift; done
        step_name=${3##*/}
        printf "main() { echo \"step %s\" >> \"\$TEST_FOLDER/calls\"; }\nmain \"\$@\"\n" "${step_name%.sh}" > "$2"'
}

# Usage: save_ticks TICKED SHOWN. Makes the file of a last run.
save_ticks() {
    mkdir -p "${answers_file%/*}"
    printf '%s\n' '25-Dec-2026 17:05:04 UTC' "steps$tab_character$1|$2" > "$answers_file"
}

# ---- What a check can look at. All of these are about the run of the check ----

offers_answers() {
    grep -Eq "Use your answers from the last run on '$time_pattern' as the defaults\? \(Y/n\)" "$run_folder/output"
}

only_base_system_ran() {
    equals 'step base-system' "$(grep '^step ' "$run_folder/calls")"
}

#@ setup-machine
reset_system
fake_quick_steps
export SUDO_USER=me

test_case "saved ticks: written, offered and used"
# Clears all ticks, and then ticks the first row. The fakes have three programs, and Enter keeps each of them. The last Enter is for Quit.
answer_script first-run setup-machine.sh 'c ||||||'
cp "$answers_file" "$test_folder/first-answers"
first_mode=$(file_mode "$answers_file")
answer_script used setup-machine.sh '||||||'
check first-run "exit code 0" has_exit_code 0
check first-run "no question about answers without a file" not offers_answers
check first-run "only the ticked step runs" only_base_system_ran
check first-run "the file starts with our header and the full time in UTC" \
    equals "# fus: answers of the last run of setup-machine
# Managed by fus: https://github.com/febkosq8/utils-scripts @ v$(version_of setup-machine.sh)
$script_time" "$(head -3 "$test_folder/first-answers")"
check first-run "besides that it has only the ticks" \
    grep -Eqx "steps${tab_character}base-system\|base-system create-user .*" <(tail -n +4 "$test_folder/first-answers")
check first-run "only the user can read it" equals 0600 "$first_mode"
# The command has several lines, and the file is at the end of the last one.
check first-run "it is written as the user, not as root" \
    grep -Fqx "$(sed -n '/^setpriv .*umask 077$/,/setup-machine-answers\.txt$/p' "$runs/first-run/calls" | tail -1)" \
    <(grep 'mv -f .*setup-machine-answers\.txt$' "$runs/first-run/calls")
check used "exit code 0" has_exit_code 0
check used "the question has the time of the last run" offers_answers
check used "Enter on the table keeps the ticks of the last run" only_base_system_ran

test_case "saved ticks: refused, and then no question as nothing differs"
answer_script refused setup-machine.sh 'n|||'
answer_script nothing-differs setup-machine.sh '||'
check refused "exit code 0" has_exit_code 0
check refused "after a no, what is set up now is ticked" called "step docker"
check nothing-differs "exit code 0" has_exit_code 0
check nothing-differs "no question" not offers_answers
check nothing-differs "the same steps run" called "step docker"

#@ setup-machine
reset_system
fake_quick_steps
export SUDO_USER=me

test_case "saved ticks: a step that is not there anymore"
save_ticks 'base-system old-step' 'base-system docker old-step'
answer_script old-step setup-machine.sh '||n|n'
check old-step "one line names it" shows_times 1 "INFO.*no such step anymore: 'old-step'\.$"
check old-step "the other step is one of the steps" shows "^  Set up  *base-system "
check old-step "it is not" not shows "^  Set up  *old-step"
check old-step "a step that had no tick has none now" not shows "^  Set up  *docker"

#@ setup-machine
reset_system
fake_quick_steps
export SUDO_USER=me

test_case "saved ticks: remote-desktop stays out without a desktop"
save_ticks 'base-system remote-desktop' 'base-system docker remote-desktop'
answer_script no-desktop setup-machine.sh '||n|n'
check no-desktop "the other ticks are offered" offers_answers
check no-desktop "the row is off limits" shows '\[-\] remote-desktop '
check no-desktop "it is not one of the steps" not shows "^  Set up  *remote-desktop"

#@ setup-machine
reset_system
fake_quick_steps
export SUDO_USER=me
save_ticks base-system 'base-system docker'
cp "$answers_file" "$test_folder/saved-answers"

test_case "saved ticks: not read and not written without questions, a state file or a table"
run_script with-defaults setup-machine.sh --defaults
answer_script no-state-file setup-machine.sh '||' --no-state-file
answer_script steps-given setup-machine.sh '' --steps docker
check with-defaults "--defaults takes what is set up now" called "step docker"
check no-state-file "--no-state-file asks nothing about it" not offers_answers
check steps-given "--steps asks nothing about it" not offers_answers
check none "the file is as it was" cmp "$test_folder/saved-answers" "$answers_file"

test_case "saved ticks: a link, a file of another user and a file with control characters are not read"
rm "$answers_file"
ln -s "$test_folder/saved-answers" "$answers_file"
answer_script with-link setup-machine.sh '|n'
check with-link "no question with a link" not offers_answers
rm "$answers_file"
save_ticks base-system 'base-system docker'
printf 'more\t\033[31mred\n' >> "$answers_file"
answer_script with-control setup-machine.sh '|n'
check with-control "no question with a control character" not offers_answers
save_ticks base-system 'base-system docker'
# A test cannot give a file to someone else, so the check for the owner gets the other result.
fake sh 'case "${2-}" in *wc*) exec dash -c "${2/-O/! -O}" "${@:3}" ;; esac; exec dash "$@"'
answer_script other-owner setup-machine.sh '|n'
check other-owner "no question with a file of another user" not offers_answers

#@ setup-machine
reset_system
fake_quick_steps
export SUDO_USER=me

test_case "saved ticks: a planted link is replaced, not followed"
save_ticks base-system 'base-system docker'
mv "$answers_file" "$test_folder/saved-answers"
ln -s "$test_folder/saved-answers" "$answers_file"
cp "$test_folder/saved-answers" "$test_folder/target-before"
answer_script writes setup-machine.sh '||'
check writes "exit code 0" has_exit_code 0
check writes "the target of the link is as it was" cmp "$test_folder/target-before" "$test_folder/saved-answers"
check writes "the file is a plain file now" test -f "$answers_file" -a ! -L "$answers_file"
