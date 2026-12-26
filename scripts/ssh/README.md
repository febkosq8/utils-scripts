# SSH Key Setup

## What does this script do?

Adds Febkosq8's public SSH keys to the current user's OpenSSH `authorized_keys` file. Existing unrelated entries are preserved, and keys already present are not added again. On Linux, a key that is only in the block of another Febkosq8 script is added here too, so it stays when that block changes. Neither platform variant removes keys that are later removed from the repository.

> [!CAUTION]
> Febkosq8 can then log in as this user. Run it only if you want that.

## Files

- [Linux script](./add-keys.sh)
- [Windows PowerShell script](./add-keys.ps1)
- [Public SSH keys](./ssh-keys.pub)

## Linux

- Prerequisites: `sh`, `awk`, `curl`, and `mktemp`.
- When `authorized_keys` is a link, as for root on Proxmox, the link stays and the file it leads to gets the keys. The link, that file and `.ssh` must belong to the user who runs the script. In a Proxmox cluster all nodes share that file, so the keys work for root on every node.

Download and run the current script from `main`:

**Run** - asks nothing and takes no options.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/add-keys.sh | sh -s --
```

## Windows

- Prerequisites: Windows PowerShell 5.1 or later and Windows OpenSSH.

Download and run the current script from `main`:

**Run** - asks nothing and takes no options.

```powershell
irm "https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/add-keys.ps1" | iex
```

The PowerShell variant maintains a marked block in `.ssh\authorized_keys`.

> [!NOTE]
> Windows OpenSSH configurations for administrator accounts may use a separate `administrators_authorized_keys` file; check the active `sshd_config` if the added keys are not used.
