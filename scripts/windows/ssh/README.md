# SSH

## What does this script do?

Adds Febkosq8's public SSH keys to the current Windows user's OpenSSH `authorized_keys` file. Existing entries are preserved and keys already present are not added again. The script only adds missing keys; it does not remove keys that are later removed from the repository.

## Prerequisites

- Windows OpenSSH (for SSH key authentication)
- Windows PowerShell 5.1 or later
- Internet access to download the public keys

## Usage

```powershell
irm "https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/windows/ssh/add-keys.ps1" | iex
```

The script updates the current user's `.ssh\authorized_keys` and maintains a marked block. It does not remove keys that are later removed from the repository. Windows OpenSSH configurations for administrator accounts may use a separate `administrators_authorized_keys` file; check the active `sshd_config` if the added keys are not used.
