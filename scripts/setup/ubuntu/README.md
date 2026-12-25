# Ubuntu Setup

## What does this script do?

This folder has the setup steps that only work on Ubuntu. Each one stops without changes on any other system. They also take the [shared options](../README.md#options) and write [state files](../README.md#state-files).

> [!IMPORTANT]
> Run Latest Git before [Git](../README.md#git), and the other two after the general [Linux setup](../README.md) scripts.

| Script | What it does |
| --- | --- |
| [Automatic updates](#automatic-updates) | Installs updates every day |
| [Quiet messages](#quiet-messages) | Hides the welcome text and apt news |
| [Latest Git](#latest-git) | Installs a newer Git than Ubuntu ships |

## Log options

All three take `--verbose`, `--state-dir` and `--no-state-file`. See the [Log options table](../README.md#log-options).

**With more detail** - shows more on screen, here for Automatic updates.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/ubuntu/auto-updates.sh | sudo sh -s -- --verbose
```

## Automatic Updates

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/ubuntu/auto-updates.sh | sudo sh
```

Looks for updates at 02:00 and installs them at 03:00, in the server's time zone. Each can start up to 15 minutes later.

| Option | Meaning | Default |
| --- | --- | --- |
| `--auto-updates-reboot-at <hour>:<minute>` | Restarts the server at this time when an update needs it, such as `03:30`. | Never |
| `--defaults` | Skips the question. | Off |

The settings are in `/etc/apt/apt.conf.d/52auto-updates`.

## Quiet Messages

**Run** - asks nothing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/ubuntu/quiet-messages.sh | sudo sh
```

Hides the `Welcome to Ubuntu` text at SSH login, and the Ubuntu Pro news that `apt` shows.

## Latest Git

**Run** - asks nothing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/ubuntu/latest-git.sh | sudo sh
```

Adds the Git team's own package source and installs Git from it.
