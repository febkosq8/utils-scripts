# Utils Scripts

## What does this repository do?

A collection of utilities, scripts, and configuration files for setup, maintenance, and everyday development tasks.

## Script index

### SSH

| Task | Platforms | Description |
| --- | --- | --- |
| [SSH key setup](./scripts/ssh/README.md) | Linux, Windows | Adds Febkosq8's public SSH keys to the current user's OpenSSH `authorized_keys` file. |

### Setup

| Task | Platforms | Description |
| --- | --- | --- |
| [Linux setup](./scripts/setup/README.md) | Linux | Sets up a Linux system step by step: updates, user, SSH, firewall, shell, and developer tools. |
| [Ubuntu setup](./scripts/setup/ubuntu/README.md) | Ubuntu | Adds automatic updates, hides Ubuntu's messages, and installs the latest Git. |
| [Proxmox setup](./scripts/setup/proxmox/README.md) | Proxmox | Creates an Ubuntu container and runs the Linux and Ubuntu setup inside it. |

## Using a script

> [!IMPORTANT]
> Before running a script, review its source and check its prerequisites.

Use its documented command to download and run the current version from the repository's `main` branch. Each script's index entry links to its usage instructions.

The setup scripts share code in [`scripts/setup/shared/`](./scripts/setup/shared). Each one downloads the parts it needs when it starts.

> [!TIP]
> Every setup script takes `--verbose` to show more detail. See [Log options](./scripts/setup/README.md#log-options).

## Adding a script

1. Place it under the appropriate category, such as `scripts/ssh/`, `scripts/setup/`, or `scripts/maintenance/`.
2. Keep platform variants, shared files, and task documentation together in that category folder; use matching filenames with platform-specific extensions.
3. Add usage notes and prerequisites to the task README, with a download-and-run command for the current `main` version.
4. Add the task to the matching category in the Script index.

## Tests

The setup scripts have tests in `tests/`. They run copies of the scripts in a temp folder with fake system commands, so they change nothing on your machine. They work on macOS and Linux, and need `bash`, `dash`, `python3`, `ssh-keygen` and `sshd`.

**All cases**

```sh
bash tests/run.sh
```

**One script** - only its cases. Replace `<scriptName>`, with the brackets, by its name without `.sh`, such as `firewall`.

```sh
bash tests/run.sh <scriptName>
```

Both show every case by name, the output of each failed one, and a table per script.

GitHub Actions runs the same cases on every push to `main` and on every pull request, split into steps by topic. The steps are listed in `STEPS` in `tests/lib/run.py`. Add a new script there and give it cases in `tests/cases.sh`, or the run fails. To check that nothing is left out:

**Check the steps**

```sh
bash tests/run.sh --check-steps
```

## License

[MIT](LICENSE).
