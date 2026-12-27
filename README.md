<div align="center">
	<img src="./builder/public/logo.svg" alt="" width="96" height="96">
	<h1>Utils Scripts</h1>
</div>

## What does this repository do?

A collection of utilities, scripts, and configuration files for setup, maintenance, and everyday development tasks.

## Build your command

Go to **[utils-scripts.febkosq8.me](https://utils-scripts.febkosq8.me)**, pick a script, choose its options, and copy the command. The code of this website is in [`builder/`](./builder/README.md).

## Disclaimer

> [!WARNING]
> These are personal scripts, shared as they are, without any warranty. They change system settings such as users, SSH and the firewall. Use them at your own risk. The author is not responsible for damage, data loss or a lockout.
>
> Read a script and check what it needs before you run it, and keep a backup. See the [license](./LICENSE).

## Script index

### SSH

| Task | Platforms | Description |
| --- | --- | --- |
| [SSH key setup](./scripts/ssh/README.md) | Linux, Windows | Adds Febkosq8's public SSH keys to the current user's OpenSSH `authorized_keys` file. |

### Setup

| Task | Platforms | Description |
| --- | --- | --- |
| [Linux setup](./scripts/setup/README.md) | Linux | Sets up a Linux system step by step: updates, user, SSH, firewall, shell, and developer tools. Works with `apt`, `dnf` and `pacman`. |
| [Proxmox setup](./scripts/setup/proxmox/README.md) | Proxmox | Creates an Ubuntu container and runs the Linux setup inside it. |

## Using a script

Use its documented command, or one from the [utils-scripts builder](https://utils-scripts.febkosq8.me), to download and run the current version from the repository's `main` branch. Each script's index entry links to its usage instructions.

The setup scripts share code in [`scripts/setup/shared/`](./scripts/setup/shared). Each one downloads the parts it needs when it starts.

> [!TIP]
> Every setup script takes `--verbose` to show more detail. See [Log options](./scripts/setup/README.md#log-options).

## Adding a script

1. Place it under the appropriate category, such as `scripts/ssh/`, `scripts/setup/`, or `scripts/maintenance/`.
2. Keep platform variants, shared files, and task documentation together in that category folder; use matching filenames with platform-specific extensions.
3. Add usage notes and prerequisites to the task README, with a download-and-run command for the current `main` version.
4. Add the script and its options to the folder's `options.json`, so the utils-scripts builder shows it.
5. Add the task to the matching category in the Script index.

## Tests

The setup scripts have tests in `tests/`. They run copies of the scripts in a temp folder with fake system commands, so they change nothing on your machine. They work on macOS and Linux, and need `bash`, `dash`, `python3`, `ssh-keygen` and `sshd`.

```sh
# Run all cases
bash tests/run.sh
```

```sh
# Run the cases of one script
bash tests/run.sh <scriptName>
```

Replace `<scriptName>`, with the brackets, by its name without `.sh`, such as `firewall`. Both show every case by name, the output of each failed one, and a table per script.

GitHub Actions runs the same cases on every push to `main` and on every pull request, with one job per area and a last job, `Summary`, with the results of all of them. The areas are listed in `STEPS` in `tests/lib/run.py`. Add a new script there and give it cases in `tests/cases/`, or the run fails. To check that nothing is left out:

```sh
# Check the areas
bash tests/run.sh --check-steps
```

## License

[MIT](LICENSE).
