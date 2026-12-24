# SSH

## What does this script do?

Adds Febkosq8's public SSH keys to the current Windows user's OpenSSH `authorized_keys` file. Existing entries are preserved and keys already present are not added again. The script only adds missing keys; it does not remove keys that are later removed from the repository.

## Prerequisites

- Windows OpenSSH (for SSH key authentication)
- Windows PowerShell 5.1 or later for the PowerShell variant
- `curl.exe` available on `PATH` for the Command Prompt variant
- Internet access to download the public keys

## Usage

Both variants download and run the current script from the repository's `main` branch.

### PowerShell

```powershell
irm "https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/windows/ssh/add-keys.ps1" | iex
```

### Command Prompt

```bat
set "script=%TEMP%\febkosq8-ssh-add-%RANDOM%.cmd"
curl.exe --fail --silent --show-error --location --output "%script%" "https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/windows/ssh/add-keys.cmd" && call "%script%"
if exist "%script%" del /q "%script%"
```

Both scripts update the current user's `.ssh\authorized_keys`. The PowerShell variant maintains a marked block; the CMD variant only appends missing keys. Neither removes keys that are later removed from the repository. Windows OpenSSH configurations for administrator accounts may use a separate `administrators_authorized_keys` file; check the active `sshd_config` if the added keys are not used.
