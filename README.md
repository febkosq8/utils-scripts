# Utils Scripts

## What does this repository do?

A collection of utilities, scripts, and configuration files for setup, maintenance, and everyday development tasks.

## Script index

### SSH

| Task | Platforms | Description |
| --- | --- | --- |
| [SSH key setup](./scripts/ssh/README.md) | Linux, Windows | Adds Febkosq8's public SSH keys to the current user's OpenSSH `authorized_keys` file. |

## Using a script

Before running a script, review its source and check its prerequisites. Use its documented command to download and run the current version from the repository's `main` branch. Each script's index entry links to its usage instructions.

## Adding a script

1. Place it under the appropriate category, such as `scripts/ssh/`, `scripts/setup/`, or `scripts/maintenance/`.
2. Keep platform variants, shared files, and task documentation together in that category folder; use matching filenames with platform-specific extensions.
3. Add usage notes and prerequisites to the task README, with a download-and-run command for the current `main` version.
4. Add the task to the matching category in the Script index.