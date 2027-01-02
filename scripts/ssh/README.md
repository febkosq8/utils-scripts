# SSH Key Setup

## What does this script do?

Adds Febkosq8's public SSH keys to the current user's OpenSSH `authorized_keys` file. The keys go in one block, between `# fus: SSH keys - start` and `# fus: SSH keys - end`, with the source in a line above each key. [Create user](../setup/README.md#create-user) uses the same block, and this script changes only the keys of its own source. If another source in the block has the same key, it moves to this one, so it is there once.

A key of this source that you have on a line of your own moves into the block, and gets the comment of the source. Your other lines stay outside of the block, as they are. A line with options, such as `from=`, always stays, and its key is not added again without them. The blocks of older versions become this one block. Neither platform variant removes keys that are later removed from the repository.

> [!CAUTION]
> Febkosq8 can then log in as this user. Run it only if you want that.

## Files

- [Linux script](./add-keys.sh)
- [Windows PowerShell script](./add-keys.ps1)
- [Public SSH keys](./ssh-keys.pub)

## Linux

- Prerequisites: `sh`, `awk`, `grep`, `curl`, and `mktemp`. Also `readlink` when `authorized_keys` is a link.
- When `authorized_keys` is a link, as for root on Proxmox, the link stays and the file it leads to gets the keys. The link, that file and `.ssh` must belong to the user who runs the script. In a Proxmox cluster all nodes share that file, so the keys work for root on every node.

Download and run the script from the latest release:

**Run** - asks nothing and takes no options.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/add-keys.sh | sh -s --
```

## Windows

- Prerequisites: Windows PowerShell 5.1 or later and Windows OpenSSH.
- When `authorized_keys` is a link, the script changes nothing and says where the link leads.

Download and run the script from the latest release:

**Run** - asks nothing and takes no options.

```powershell
irm "https://github.com/febkosq8/utils-scripts/releases/latest/download/add-keys.ps1" | iex
```

The PowerShell variant writes the same block in `.ssh\authorized_keys`.

> [!NOTE]
> Windows OpenSSH configurations for administrator accounts may use a separate `administrators_authorized_keys` file; check the active `sshd_config` if the added keys are not used.
