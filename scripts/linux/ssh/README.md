# SSH

## What does this script do?

Adds Febkosq8's public SSH keys to the current Linux or Unix-like user's `~/.ssh/authorized_keys` file without duplicates. Existing keys outside the managed block are preserved.

## Prerequisites

- `sh`
- `awk`
- `curl`
- `mktemp`

## Usage

From the repository root:

```sh
sh scripts/linux/ssh/add-keys.sh
```

Or download and run it without cloning the repository:

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/linux/ssh/add-keys.sh | sh
```
