# Agent Guidance

## Purpose

This repository is a public collection of utilities and scripts for setup, maintenance, development, and operations tasks.

## Repository principles

- Keep scripts small, focused, and easy to understand.
- Prefer non-destructive behavior and make destructive actions explicit.
- Never commit credentials, tokens, private keys, personal data, or environment-specific secrets.
- Do not add hard-coded machine paths or assumptions when a portable equivalent is available.
- Preserve cross-platform compatibility when practical.
- Add prerequisites and usage instructions when they are needed to run a script safely.

## Scripts

- Place scripts under their primary category in `scripts/` (for example, `scripts/ssh/`), not in top-level platform folders.
- Keep platform variants, shared files, and documentation together in the category folder; use the same task-oriented basename with platform-specific extensions when possible.
- Use clear, descriptive filenames.
- Include a brief purpose and usage section in script comments or nearby documentation.
- Document downloading and running the script from the latest release as the default and only invocation; do not add local-checkout invocation instructions unless explicitly requested.
- Download scripts and their public companion files from `https://github.com/febkosq8/utils-scripts/releases/latest/download/<fileName>`, never from `main`. That address redirects, so `curl` needs `-L`, and `--proto-redir '=https'` where it has `--proto '=https'`.
- `.github/workflows/release.yml` makes a release each time the tests pass for a push to `main`. It attaches every file under `scripts/`, except `README.md`, `options.json` and the `xray` folders. A release has no folders, so give each file a name that no other file under `scripts/` has, with only letters, digits, dots, `-` and `_`.
- Validate arguments and fail with useful errors.
- Avoid unrelated changes and side effects outside the script's stated purpose.
- Clean up temporary files created during execution.

## Shared code for the setup scripts

- Code that two or more scripts in `scripts/setup/` need lives once, in `scripts/setup/shared/`: `common.sh` (log lines, errors, state file), `questions.sh` (questions, checks and the status line), `keys.sh` (SSH keys and GitHub) and `gpg.sh` (GPG keys). `login-summary.sh` stands alone and loads nothing.
- A script in `scripts/setup/` works on `apt`, `dnf` and `pacman` systems, or says in its machine checks why it cannot. Use only packages from a source the system trusts, and call `enable_epel` before you install a package that RHEL-like systems only have in EPEL.
- Install packages with `install_packages`. With `--no-system-update`, it never updates or removes one that is installed already. Where a script must call the package manager itself, check `$no_system_update` and use `new_packages` first. A step of `setup-machine.sh` that updates packages all the same goes in `still_updates`.
- `awk` code must run in `mawk`, `gawk` and the `awk` of macOS. Never name a variable after a `gawk` keyword, such as `include`, `load`, `func` or `namespace`.
- Each script has the same loader block. `main` starts with `load_shared` and the files it needs, in that order. Change the block in all scripts at once.
- A new script in `scripts/setup/` is also a step of `setup-machine.sh`: add its name to `all_steps` in the place where it must run, and to `user_steps` when it must run without root. Give it a group and a help text in `step_about`; the steps of a group stand next to each other in `all_steps`. Add its check to `look_around`, in the same order. The check only looks for a mark or a command, never for a setting. A note has at most 28 characters and a help text at most 45, so that the list and its table fit in 80 columns. When the step can never work on this machine, as `remote-desktop` without a desktop, `look_around` also puts it in `tick_blocked`, and `--steps` refuses it. That check and its reason are shared with the script of the step. Then add it to `--steps` in `options.json`. Its `usage` must have `[--defaults]` exactly when it takes that, as `setup-machine.sh` reads it there.
- A script that installs a program or changes settings also has `--uninstall`, in a function `uninstall`. It removes only what the script made and the packages of the program, with `remove_packages`, `check_gone`, `stop_service`, `is_managed` and `remove_block`. Never guess an old state that the script did not keep. The user's own files stay, and the script says where they are. It asks nothing, as the option itself is the yes. Only data that can be deleted too gets a question of its own, `ask_delete_data`, which keeps it by default, and the option `--delete-data`. It goes only after the program, with `delete_data_folder`. `setup-machine.sh` asks that right after its own question, and passes the option on. Add such a step to `uninstall_steps` and `uninstall_text` in `setup-machine.sh`, to `--uninstall` in `options.json` and to the table in the README. One with data also goes in `data_steps`, in `data_folders` and `ask_delete_data` of `questions.sh`, and in `--delete-data` of `options.json`. Leave a step out when removing it could lock the user out or open the machine, as with `harden-ssh`.
- The loader downloads from the latest release, never from a local folder. Keep the last line of a shared file as it is, because the loader checks it.
- Raise `# Version:` in a shared file when you change it, and `version` in a script when you change that.
- A function in a shared file replaces one with the same name in a script, so do not reuse a name. Only `say_as` is there twice on purpose, as `common.sh` adds the colors.
- Print a color only with the `$color_...` values of `common.sh`. They are empty without a terminal, and their codes never reach the state file.
- An option that turns off what is on by default has the name of the option that turns it on, with `--no-` in front. Both together are an error.
- State files go in the home folder of the user who ran the script, also with `sudo`. Root never writes, links or deletes there itself, as a planted link could hit any file: use `state_as`. For any other file in a user's home folder, use `user_write` or `runuser`.
- Before a script replaces or removes a whole file of the system, it calls `save_own`, which saves a dated copy when the file is not ours. When a program must accept the new file, check it before it is in place, or put the old one back.
- A script with a temporary folder removes it in its own exit trap, which ends with `state_end`. A question never changes that trap. A function in `keys.sh` keeps its folder in `$fetch_dir`, which `state_end` removes.
- To save an answer for the next run, set `save_as=<name>` right before the question. Never do that for root or password login, sudo without a password, Docker without sudo, a key or its source, or a question that asks if the script may go on. For such a row in a `tick` table, use `save_without`. Do not change a name later, as old files have it.
- Ask every yes/no question with `ask_yes`. It takes `y` or `n` without Enter, and drops an Enter that comes right behind the letter, so that it never answers the next question. Only the last question before a script changes something, right below a summary of it, is `ask_buttons`, with a verb on the first button, such as Run or Create, and Cancel on the second.
- `state_start` prints the header of each script with `header_show`, only on a terminal and never in the state file. A script prints no title of its own.
- The review page of `setup-machine.sh` is `show_review`, with its rows from `review_rows`. A step that can end a login or restart the machine gets a `Take care` row there. After a run from the list, `ask_menu` offers the way back. What one run of steps leaves is emptied in `run_reset`, so a new variable of that kind goes in there.
- A script with more than one question asks them all in one function, `questions`, and runs it with `back_run questions '<names>'`, so that `$` goes to the question before. The names are the variables that an option or an answer sets. Nothing on the system changes in that function. If that cannot be, call `back_end` right before the change. Return on a filled `$back` right after a question, before a check, a slow command or a `fail`. Run a slow lookup with `once`. When a question is about something that its text does not name, such as which keys go, put that in `ask_about`, so that an earlier yes never counts for something else.
- `proxmox/proxmox-container.sh` never waits for a person after the user confirms. The exception is an existing container: `setup-machine.sh` runs inside it on the terminal and asks its own questions. Something only the user can do goes in its to-do script with `todo_add`, which root runs, so it stays in a folder that only root can change and holds no secret. That script has `common.sh` inside, so it works offline.
- What the user must do on Proxmox goes in a block of its own with `block_start`, `block_command` and `block_end`, never only in a log line: first the command, then what it does. Name the machine with `$this_host`.
- Put an empty line between two parts of the output with `gap`, never with `printf '\n'`, so there are never two in a row. After text that is printed without `say`, first set `line_before='' file_gap=''`.
- Show an error with `error`, or with `fail` when the script must stop, never with `say ERROR`: errors take another way to the state file, and these two keep the lines in order. Never call them, or `gap`, in `$()`, in a pipe or with the output sent elsewhere.
- Call `take_terminal` before a script reads from the terminal or changes it in a way of its own, such as `passwd </dev/tty`. Questions and `on_terminal` do that already. With `curl ... | sudo sh`, sudo starts the script in the background, and without this it can hang without a word.
- Read the size of the terminal with `tty_size`, never with `stty size`, as that also changes the terminal on Ubuntu 26.04.
- `proxmox-container.sh` and `setup-machine.sh` have a status line on the last row, from `status_start`. It is drawn every second, also while a question waits or a step of `setup-machine.sh` has the terminal. So never write to the last row or change which rows scroll, and draw a line that changes in one `printf`. Call `status_stop` before another script with a status line gets the terminal.
- A warning that only helps someone who is logged in to the machine, such as to open a new terminal, uses `warn_alone`. It is left out when `proxmox-container.sh` runs the script. If it is about this SSH session or a new terminal, use `warn_session`: then `setup-machine.sh` also leaves it out, and says it once at its end. A new script that uses it goes in `warn_at_end` of `setup-machine.sh`. Use `warn` when in doubt.
- Start every command that changes the system with `run`, so it is shown before it runs. Use `show_write` before the script writes a file itself, `show_command` when the output of the command goes somewhere else, and `show_read` for a command that only reads. Leave out temporary files. Never give these a key, a password or a token: show a placeholder such as `'<privateKey>'` with `say RUN`.
- A file that is all ours starts with `fus_header NAME` and has no end line. In a file that is ours only in part, our part starts with `fus_start NAME` and ends with `fus_end NAME`. NAME says in a few plain words what it is. A line such as `#!` stays first. A rerun must replace all that is ours. A file that no sync run writes again, such as saved answers, starts with `fus_tag` only. Leave all of these out of files that take no comments, private keys and text that people see.
- The link line of all these ends with the version of the script that wrote it, such as `@ v1.9.0`. Both forms also have a `Last sync` line. Every run renews the two, also when nothing else is new. Compare with `fus_same`, which leaves the version and that line out, so they never cause a question, a warning or a `.bak`. Put them in a text that is copied, such as `login-summary.sh`, with `fus_stamp`. They are not in the files of this repo. `add-keys.sh` and `add-keys.ps1` write these lines themselves, so each has its own version to raise. Find our own files with `is_managed`, and blocks with `block_marks`, as both also know the marks of earlier versions.
- To add a check of the machine, put it between `machine_start` and `machine_end`: `machine_check "QUESTION"`, then `machine_passed` or `machine_failed` with the text. A check that two or more scripts need goes in `common.sh`. Checks of options and answers stay where they are.
- In a README, each script starts with its main command under the bold label **Interactive mode**, or **Run** if it asks nothing. It ends with `sh -s --`, so options can be typed right behind it. Below it comes **Examples with CLI flags**, with one code block per example: first a short comment that says what it does, then the full command. The first example is `--verbose`. Two examples of one script never have the same comment.
- Every other code block in a README also starts with such a comment, without a label above it. Use only plain words in these comments, no quotes, brackets, question marks or other signs, as zsh can choke on them when pasted.
- In a README, put a sentence that matters in a quote box instead of the text, about one per script section and never in a table or list: `> [!CAUTION]` can lock you out or gives away control, `> [!WARNING]` a real risk, `> [!IMPORTANT]` needed for it to work, `> [!TIP]` handy, `> [!NOTE]` good to know.
- Write each value the reader must replace as `<camelCase>`, with a name that says what goes there, such as `<userName>` or `<urlToPublicKeys>`. Use the same name for the same value in every README (inside code marks), in the help text and messages of the scripts (inside quotes) and in `options.json`. `<none>` is not one of those.
- Show a value that is empty as `<none>`, without quotes: `$none_text` from `common.sh`, escaped where it goes into HTML, and never in a command, an option or a value that a script reads.
- In a sentence that a script shows, put single quotes around every part that is filled in at run time, also counts and durations: `All '4' checks passed.` Not in the front of a log line, `Label: value` lines, tables, lists, usage text, commands to copy and output of other programs.
- The steps of `setup-machine.sh` are a list with groups, from `tick_list` of `questions.sh`: the state is on the right, and one help line is below the picked row. Set up is green, not set up is dim, and set up by someone else is yellow. A terminal without single keys shows them as a table with numbers, so `tick` still gets its table too.
- Every other list to choose from is a table, also with one column: give `choose` or `tick` a header line, and line up the columns with `table_rows`. A cell that is only a value, such as `vmbr0` or `2 guests`, gets no quotes. In a cell with words, the part that is filled in does: `Downloaded on 'local'`. A row that is no real entry, such as `<none>` or Other, fills every column too, with `<none>` where it has nothing to show. `table_rows` makes that of an empty cell and of `-`. In a table of settings, `tick` puts On or Off in the `Now` cell of an on/off row, so `<none>` there is only for an empty value.
- Show public SSH keys only with `key_table` or `key_tick` of `keys.sh`, never as fingerprints. Read all sources first, and show one list without doubles. When the user chose a source in a question, that is `key_tick`, where Enter accepts the keys with a tick. Without a question it is `key_table`. The keys that are written must be exactly those, so do not read a source again after it, or pass the keys on, as with `--only-public-ssh-keys`. A key that leaves the file needs a question with no as the default, or a warning when nothing is asked.
- Write every time in full and in UTC: `utc_time` for text, `state_stamp` for file names. Lines from shared parts have the tag `[core]`.

## Tests

- The cases are in `tests/cases/`, one or more files per area. A block starts with `#@ name`, the scripts it covers, and has a fake system of its own. How to write one is at the top of `tests/lib/checks.sh`, the ways to run a script are in `tests/lib/helpers.sh`, and the fake commands in `tests/lib/fakes.sh` and `tests/fakes/`.
- Give each variable, function and run a full name with one meaning, such as `state_file`, never one letter.
- Each case makes the values it needs itself. Nothing is shared between blocks, and a run never overwrites what a check still looks at: give each run a name of its own.
- Write one step or one `check` per line, each check with its own text, in lines of at most about 130 characters, like the scripts. Do not collect problems in a list by hand.
- Test a function directly with `run_function` or `answer_function` when a full run adds nothing. Many values for one check go in one such run, not in a run of the script for each.
- Check a thing once. Before you add a case, look for one that already does that run, and add a `check` there.
- Never check an exact duration, wait a fixed time, or use something that only works on macOS or on a fast computer.
- On GitHub, every case also runs as root in a container of each system in `SYSTEMS` in `tests/lib/run.py`. So a case never depends on who runs it, and a tool that a case newly needs goes in `install` of each system in `tests.yml`.
- A helper that only one file uses goes at the top of that file.
- A command that does not exist, a run on a terminal that hangs and an answer that no question took each fail the case by themselves.
- `tests/run.sh --checks` fails for a variable with a name of one letter and for a line of over 140 characters.

## Options files

Each script folder has an `options.json` that follows `options.schema.json` at the repository root. The utils-scripts builder in `builder/` reads it to build the command for the options a user picks.

- List every script in the folder and every option its argument parser accepts, except `-h`/`--help`.
- Update it in the same change whenever a script's options, defaults, run command or README wording change.
- Keep `baseCommand` and `commandTemplate` the same as the README's run command; `{args}` is where the chosen options go.
- Set `interactive` to `true` exactly when the README label of the script is **Interactive mode**. Leave it out for **Run**. The builder then opens with the plain command, and shows the options when the user chooses **Pick options**.
- Keep `url` on `raw.githubusercontent.com` and `main`. The builder only opens it for reading, and a release address would save the file instead of showing it.
- When an option belongs to another one, give it `requires`, also when the script turns the other one on by itself. When a choice such as a skipped step makes options useless, list them in its `disables`. The builder then turns those fields off, with a tag that says what they need.
- When an option is required only if nothing else gives its value, list those other flags in its `requiredWithout`.
- When a script needs at least one of several options, add them to its `needsOneOf`. When one choice needs another option, use `choiceRequires`, and `mustInclude` for a choice that must always be there.
- `group` is the tab of an option and `section` the card inside that tab. In a tab with sections, give every option one, and keep related options next to each other with the main one first.
- Give a value that has rules its `checks`, one for each rule, with an `error` that says exactly what is wrong. Never refuse a value that the script takes. Add an `example` too, as the builder shows it below the error.

## X-ray files

Each script has an `xray/<scriptId>.json` next to its `options.json`, in the form of `xray.schema.json` at the repository root. The X-ray tab of the builder shows it: each step of the script, every file it touches and why, and how to do it by hand.

- Change it in the same change as the script, and set its `scriptVersion` to the new `version`. `tests/run.sh --checks` fails until the two are the same. Read what changed in the script before you raise it, also when no step changed.
- It must show everything that the script and the shared functions it calls do, for every system and option. Take it from the code, never from a README. List every file that can be made, changed, moved or deleted, also links, folders, backups and temporary files, but not one that is only read.
- A file that is there only during the run has `"temporary": true` in every entry, also in the one that deletes it. Write one entry for each thing that is done to a file, in its own step. The builder shows all entries of a path as one.
- When a file is created only when it is missing, and else changed, say so in the `when` of its `create` entry itself, not only in that of the step. The builder then calls it "Created or changed". Without that `when` it is "Created", also when a later step changes it.
- A step that can really cost someone their login, network access or sudo has `"canLockOut": true`, but not one that only checks this. An effect that removes something says "Removes" or "Deletes" in its `action`. The builder marks both in the list of steps.
- What every setup script does at its start and end is once in `scripts/setup/xray/shared.json`. A script that loads `shared/` has `"shared": true`. Its `sharedVersions` has the `# Version:` of each file in `shared/`, and the checks fail when one is missing, gone or different. Then correct `shared.json` and the X-rays of the scripts that call what changed, and set the version last.
- A run, step, file, effect or command that is only for some systems has `systems`. When options decide if it happens, it has `onlyWith` or `notWith`, with entries such as `--docker` or `--steps=docker`. The builder leaves out what does not happen with the command of the user, so these must be true in the code of the script.
  - `notWith` goes first: with one of these options it is skipped. With one of `onlyWith` it happens, and it is skipped when that option is there with other values only.
  - `otherwise` says what happens without any option of `onlyWith`: `skipped` (when left out), `happens`, or `asked` when an answer can lead to it too. `asked` can also stand without `onlyWith`, for a question that no option answers. `withDefaults` then says what `--defaults` does: `skipped` (when left out) or `happens`.
  - When two options must both be there, use the one that decides and name the other in `when`. When the fields cannot say it truly, leave them out and explain it in `when`. Never hide a step that can happen.
- `flags` has the options that change how something is done, never one that is in `onlyWith` or `notWith` there. `when` says what depends on the machine, in words that are right both when the script asks and when it does not.
- `systemOption` names the option whose value tells the system, with the start of each value that it takes. The builder then shows that system.
- The commands in `manual` give the same result as the script and never skip one of its safety checks. Say in `note` or `what` when something can lock the user out, delete data or open a port.
- Use plain words, `<camelCase>` for a value that differs, and no names or addresses of real machines.

## utils-scripts builder

- Use the components and theme colors of `@febkosq8/arc` wherever it has them. Build a new component only for what arc lacks, out of arc parts.
- Keep what makes the command in `builder/src/helpers/command.ts`, without React. Every value goes through its quoting. That quoting is for `sh`: the first `.ps1` script that takes options needs its own, with single quotes and `'` doubled.
- The builder has no tests. Do not add any.
- Never add the name of a script or an option to the builder. All of it comes from `options.json` and the X-ray files.
- The live site reads each `options.json` from `main` on GitHub, and uses the copies from the build for all of them when one fails. It does the same for an X-ray file and `shared.json`, when the user opens the tab. Show what comes from GitHub only as text, never as HTML, and check a new kind of link in `isUsable` of `builder/src/helpers/scripts.ts`.
- When `options.schema.json` changes, change `builder/src/interfaces/Options.ts` too, and `Xray.ts` there for `xray.schema.json`. Raise `schemaVersion` when a site that is already open or not yet rebuilt could not use the new files.
- Run `pnpm prettier` and `pnpm build` before you finish.

## README index

Keep the category-based Script index in `README.md` accurate:

- Add each public script to the index.
- Provide its name, supported platforms, and a concise description.
- Link to the task README, which links to the individual files.
- Remove entries for scripts that are deleted or renamed.
- Do not add placeholder entries.
- Every script `README.md` must include a `What does this script do?` section describing the script's purpose.
- The repository-level `README.md` must include a `What does this repository do?` section.

## Validation

Before finishing a script change:

1. Review the script for accidental destructive behavior or secret exposure.
2. Run the smallest relevant syntax check or test.
3. Test documented usage with safe inputs.
4. Update `README.md` if a script was added, renamed, or removed.
5. Update the folder's `options.json` if an option, default or run command changed.
6. Update the X-ray file of the script, and its `scriptVersion`.
