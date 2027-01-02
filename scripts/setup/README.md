# Linux Setup

## What does this script do?

This folder has one small script for each step of setting up a Linux system. Run only the ones you need, in the order below.

They work on systems that use systemd and `apt`, `dnf` or `pacman`, such as Debian, Ubuntu, Kali, Proxmox, Fedora, Rocky Linux and Arch. A script that cannot work on your system says so and stops before it changes anything. To make a new container and run all of this inside it, run the [Proxmox script](./proxmox/README.md) on the Proxmox host.

> [!TIP]
> You can run a script again. It updates its own settings and leaves the rest alone.

A file that a script manages as a whole starts with a line such as `# fus: SSH server settings`. fus is short for febkosq8-utils-scripts. Put your own lines in another file, as the next run replaces all of it. In a file that is also yours, such as `.bashrc`, our part is between a line that ends in `- start` and one that ends in `- end`. Put your own lines outside of those two. The line `# Managed by fus:` ends with the version of the script that wrote it, such as `@ v1.9.0`. The line `# Last sync:` has the time of the last run that wrote it.

## Options

Every setting has an option. The script checks each answer at once, and asks again if something is wrong.

> [!TIP]
> - The script asks about most options you leave out. Enter picks the default. In `(y/N)` the default is the capital letter. Press `y` or `n` to answer. That needs no Enter, except on a simple terminal.
> - Press `$` to go back to the question before, in every script that asks more than one. Your earlier answers are the defaults then. In Machine setup it does not go back to the step before.
> - It does not ask what it knows already or what has only one answer, but says what it uses. Most defaults are what is set on the machine now, also when you set it by hand.
> - A list takes one entry: `[Up/Down] Move`, `[Enter] Accept`. A number jumps to that row.
> - A checkbox list takes several: `[Up/Down] Move`, `[Space] Select`, `[Enter] Accept`, `[A] Select all`, `[C] Clear all selection`.
> - The last question of Machine setup and of a new Proxmox container has two buttons: `[Left/Right] Choose`, `[Enter] Accept`. `y` and `n` work too.
> - On a simple terminal you type the numbers instead. A checkbox list then also takes `all` or `none`.
> - To set options, type them at the end of the command, right after `-s --`.
> - Replace the parts in `< >`, with the brackets, by your own values. Only `<none>` is no such part: it shows that there is no value.

Add `--defaults` to skip the questions and use the default for everything you leave out. This also happens when there is no terminal, such as in automation. The script then stops if a required option is missing. A wrong option always stops it. Cloudflared, VS Code Tunnel, Login messages, Latest Git and Quiet messages have no questions of their own, so they do not take `--defaults`.

Before it asks or changes anything, a script checks the machine and shows each check. If one fails, it stops there.

These options are shared:

| Option | Meaning | Default |
| --- | --- | --- |
| `--defaults` | Skips the questions and uses the defaults. Only for scripts that ask something. | Off |
| `-h`, `--help` | Shows the script name, version and options, then stops. | Off |

## Log options

In a terminal, each script starts with a header: its name and version, and below that the host, the system and the user. The header is only on the screen, not in the state file.

In a terminal the log lines and lists have colors too. To turn them off, put `NO_COLOR=1` right before `sh` in the command.

A line with `[RUN]` shows each command that changes your system, or each file a script writes, right before it happens. Keys and passwords are never in it.

Every script takes these:

| Option | Meaning | Default |
| --- | --- | --- |
| `--verbose` | Shows more detail on screen, such as when each check starts and ends. The state file always has it. | Off |
| `--state-dir <pathToStateFolder>` | Writes the state file to `<pathToStateFolder>`. A new folder is open only to you. A folder that already exists keeps its permissions. If root runs the script and one user controls the folder, the files belong to that user. If several users can change it, the script stops. On Ubuntu that includes folders in `/var/log`. | `~/.local/state/febkosq8-utils-scripts` |
| `--no-state-file` | Leaves no state file or other log on this machine. If a run fails, there is then nothing to look at afterwards. Cannot be used with `--state-dir`. | Off |

## Shared files

Code that several scripts need is in [`shared/`](./shared). A script first downloads the files it needs from the [latest release](https://github.com/febkosq8/utils-scripts/releases/latest) into a private temp folder, loads them and deletes them. If one is missing or incomplete, the script stops before it asks or changes anything.

## State files

Unless you give `--no-state-file`, each run writes a state file with everything it printed, the shared files it loaded, the options and answers it got, and its exit code. Use it to see what went wrong. The times are in UTC.

- Where: `~/.local/state/febkosq8-utils-scripts/`, unless you give `--state-dir`. With `sudo` it is in your own home folder too, and the files are yours. Without root, it is in `$XDG_STATE_HOME` instead of `~/.local/state` when that is set.
- Name: `<dateAndTime>_UTC-<scriptName>.log`, such as `25-Dec-2026_17-05-04_UTC-firewall.log`. Files of older versions have the script name first, and keep that name.
- Kept: the last 10 runs of each script, with old and new names together. Older ones are deleted.

### Answers of the last run

[Machine setup](#machine-setup) and a new [Proxmox container](./proxmox/README.md#proxmox-container) save your answers in `<scriptName>-answers.txt`, in the folder of the state files. Only you can read it. The next run asks if it should use them as the defaults. You still see every question.

Never saved: root or password login, sudo without a password, Docker without `sudo`, and anything about keys. Delete the file to forget the answers. With `--defaults`, `--no-state-file` or no terminal, the file is not read or written.

## Order

To set up a new machine, or to bring an old one in line, use [Machine setup](#machine-setup). It runs these scripts for you.

| # | Script | What it does | Run as |
| --- | --- | --- | --- |
| 1 | [Base system](#base-system) | Updates, basic tools and time sync | root |
| 2 | [Create user](#create-user) | A user with sudo and SSH keys | root |
| 3 | [Latest Git](#latest-git) | The newest Git from a trusted source | root |
| 4 | [Git](#git) | Name, email, signing | your user |
| 5 | [Tailscale](#tailscale) | Private network access | root |
| 6 | [Harden SSH](#harden-ssh) | Own port, limits who can log in | root |
| 7 | [Firewall](#firewall) | Blocks everything except SSH | root |
| 8 | [Fail2Ban](#fail2ban) | Bans repeated failed logins | root |
| 9 | [Shell profile](#shell-profile) | Bash and zsh settings | your user |
| 10 | [Docker](#docker) | Containers | root |
| 11 | [Node.js](#nodejs) | nvm, Node.js, pnpm, PM2 | your user |
| 12 | [Cloudflared](#cloudflared) | Cloudflare Tunnel program | root |
| 13 | [Login messages](#login-messages) | Warning banner and system summary | root |
| 14 | [VS Code Tunnel](#vs-code-tunnel) | Opens this computer in VS Code or a browser from anywhere | your user |
| 15 | [Remote desktop](#remote-desktop) | Open the desktop from another computer | root |
| 16 | [Quiet messages](#quiet-messages) | Hides the welcome text and package news | root |
| 17 | [Automatic updates](#automatic-updates) | Installs updates every day | root |

> [!IMPORTANT]
> The commands need `curl`, `sudo` and access to GitHub. If you are logged in as root and `sudo` is missing, leave the word `sudo` out.

On Arch, run [Base system](#base-system) first, also when you come back later. It updates the package list, which the other scripts need.

## Without package updates

Some machines must not get package updates from a script. On a UniFi gateway, for example, an update of the system's packages can break UniFi OS. For those, [Machine setup](#machine-setup), [Base system](#base-system) and the [Proxmox container](./proxmox/README.md#proxmox-container) have `--no-system-update`:

```sh
# Add the missing basic tools and update nothing
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/base-system.sh | sudo sh -s -- --no-system-update
```

- No installed package gets another version, and none is removed. Reading the package lists still happens.
- Missing packages are still installed. When one needs an update or a removal of another package, it is left out, and a line says so. A step that cannot do without it then stops.
- On Arch nothing new is installed, as Arch supports a new package only together with a full update.

In Machine setup it holds for every step, with these exceptions:

| Step | What still happens |
| --- | --- |
| `latest-git` | It updates Git and what Git needs, as that is its only job. On Arch it stops instead |
| `tailscale`, `docker` | When the program is not there yet, its own installer runs. That can also update or remove a package |
| `auto-updates` | It updates nothing now, but turns on updates for every day |
| `node`, `vscode-tunnel` | They update Node.js, npm packages and the VS Code program of your user, which are not system packages |

> [!WARNING]
> These scripts are not made for UniFi OS, and `--no-system-update` does not make every step safe there. UniFi manages the firewall, the network and SSH of a gateway itself. So leave out `firewall`, `fail2ban`, `docker` and `tailscale`, which change firewall or network rules, `harden-ssh` and `login-messages`, which change the SSH server and can lock you out, and `latest-git` and `auto-updates`, which update packages.

## Machine Setup

**Interactive mode** - shows what is set up here, and asks which steps to run.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/setup-machine.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/setup-machine.sh | sudo sh -s -- --verbose
```

```sh
# Run only these two steps
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/setup-machine.sh | sudo sh -s -- --steps firewall,fail2ban
```

```sh
# Ask nothing and run every step that starts ticked
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/setup-machine.sh | sudo sh -s -- --defaults
```

```sh
# Uninstall Node.js and Docker
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/setup-machine.sh | sudo sh -s -- --uninstall node,docker
```

```sh
# Update no packages that are installed already
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/setup-machine.sh | sudo sh -s -- --no-system-update
```

Sets up a machine with the newest version of these scripts. The machine can be new, or set up already, also by hand or with an older version. It works on `apt`, `dnf` and `pacman` systems. It looks at what is set up, and runs the script of each ticked step in the order above.

The steps are in a list with groups, such as System and Network and security. Each row has its box, the name of the step and its current state. The line below the step you are on says what it does, with a note about this machine if there is one. In a low window the list scrolls. The keys are `[Up/Down] Move`, `[Space] Select`, `[Enter] Accept`, `[A] Select all`, `[C] Clear all selection` and `[$] Back`.

Before anything runs, a review page shows what will be set up, what will be uninstalled, which data will be deleted, and what to take care of. Then you choose `[Run]` or `[Cancel]` with `[Left/Right]` and `[Enter]`, or press `y` or `n`. Cancel changes nothing. Each script asks its own questions. If a step fails, the others still run. At the end a table shows how each step went, with a command that runs only the ones that are not done. Below it, it says once if you should test SSH from a new terminal, or log in again.

After a run from the list, you choose `Quit` or `Back to the menu`. The menu looks at the machine again, so the list shows how it is now. A user that you just made with `create-user` then counts too, for the steps that run as your user. With `--steps`, `--uninstall`, `--defaults` or no terminal, the script ends right after the table.

> [!CAUTION]
> The step `harden-ssh` turns root login and password login off, unless you say yes to them. First make sure that you can log in with an SSH key. If you are connected over SSH, run this in `tmux` or on the console, as a step can cut the connection.

| Option | Meaning | Default |
| --- | --- | --- |
| `--steps <stepName>,<stepName>` | Runs only these steps, without the list. A step has the name of its script without `.sh`. You can repeat it. | The steps that start ticked |
| `--uninstall <stepName>,<stepName>` | Uninstalls what these steps set up, without the list. It runs after the steps of `--steps`. You can repeat it. | `<none>` |
| `--delete-data <stepName>,<stepName>` | Also deletes the data of these steps, for good. It works for `tailscale`, `node`, `docker`, `cloudflared` and `vscode-tunnel`, and each one must be in `--uninstall` too. You can repeat it. | `<none>` |
| `--user <userName>` | The user for the steps that do not run as root. | The user who called `sudo`, or the only normal user, or root when there is none. With more than one, it asks, or stops when it cannot ask |
| `--no-system-update` | Updates and removes no installed packages. Some steps are an exception, see [Without package updates](#without-package-updates). | Off |

The steps `git`, `shell-profile`, `node` and `vscode-tunnel` run as your user, the others as root. It does not run on a Proxmox host. Run it inside each container or VM.

What the list says about each step. On a simple terminal the list is a table with numbers, with the note in a column of its own:

| Current state | Color | Meaning |
| --- | --- | --- |
| Set up by our script | Green | One of these scripts set it up. |
| Set up, not by our script | Yellow | It is set up, but not by these scripts. |
| Set up | Green | It is set up. The script leaves no mark, so nobody can tell by whom. |
| Not set up | Dim | It is not there. For `base-system`: at least one of its tools is missing, and the note says which. |

What is set up starts ticked, and `base-system` always does. So on a new machine most steps start without a tick, and you tick the ones you want. These start without one, also when they are set up:

| Step | Starts without a tick |
| --- | --- |
| `create-user` | Unless it made a user here before |
| `harden-ssh`, `firewall`, `fail2ban`, `login-messages` | Without an SSH server |
| `firewall` | When UFW is off |
| `node` | When Node.js does not come from nvm in your home folder |
| `vscode-tunnel` | When there is no normal user |

You cannot tick `remote-desktop` on a machine without a desktop that xRDP can open. Its box is `[-]` then, and `--steps remote-desktop` stops with an error. See [Remote Desktop](#remote-desktop) for the desktops that work.

When one of these is set up but not ticked, the script asks if it must be uninstalled. Without a yes it stays, and `--defaults` never uninstalls anything by itself. When a step has data here, a second question asks if that stays. In the table below, *Asked* marks it. Login messages and automatic updates are only offered when our script set them up. The script of each one does the same with `--uninstall`, and also deletes the data with `--delete-data`:

| Step | What goes | What stays |
| --- | --- | --- |
| `latest-git` | The package source of the newest Git. On Ubuntu also when you added it yourself | Git, in the version it has, and on Ubuntu `software-properties-common` and `unattended-upgrades` |
| `tailscale` | Tailscale and its network forwarding file. Not when the firewall allows SSH over Tailscale only, or not at all | *Asked:* the sign-in on this machine |
| `fail2ban` | Fail2Ban and our settings | Your own settings files |
| `shell-profile` | Our settings in `.bashrc` and `.zshrc`, and the zsh plugins from GitHub | Your own lines, zsh and your default shell |
| `node` | nvm, all its Node.js versions and global packages, PM2 at boot, and the lines in `.bashrc`, `.zshrc`, `.profile` and `.bash_profile` that load them | A Node.js from another source. *Asked:* the packages in the folder of pnpm |
| `docker` | Docker and its package source. All containers stop | The group `docker` and who is in it. *Asked:* images, containers and volumes |
| `cloudflared` | cloudflared, its service with the token in it, and its package source | *Asked:* the sign-in and the tunnel settings, in `~/.cloudflared` and `/etc/cloudflared` |
| `login-messages` | The banner and the login summary | A copy of the banner, and an `/etc/ssh/sshrc` of your own |
| `vscode-tunnel` | The tunnel service, its sign-in and the program | The services of your user still start with the computer. *Asked:* the settings in `~/.vscode/cli` |
| `remote-desktop` | xRDP, its firewall rule and our `.xsession` files | The desktop, and a copy of each `.xsession` |
| `quiet-messages` | The `# fus:` in front of the lines that show the welcome text. The package news of Ubuntu is on again | Everything else in these files, also a welcome text that you or a version before 1.6.1 turned off |
| `auto-updates` | Our settings and update times. Security updates then do not install by themselves anymore, unless the system has its own settings for that | The package that installs the updates |

The steps `base-system`, `create-user`, `git`, `harden-ssh` and `firewall` have no uninstall, as removing them could lock you out or open the machine. Without a tick, they stay as they are.

With `--defaults`, Tailscale and VS Code Tunnel do not wait for a sign-in. With `--state-dir`, only the steps that run as root write their state file there.

## Base System

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/base-system.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/base-system.sh | sudo sh -s -- --verbose
```

```sh
# Set the time zone
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/base-system.sh | sudo sh -s -- --timezone Europe/London
```

```sh
# Ask nothing and use the defaults
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/base-system.sh | sudo sh -s -- --defaults
```

Updates every installed package, installs `sudo`, `vim`, `ping`, `curl`, `wget`, `gnupg`, `htop`, `unzip`, `jq`, `rsync`, `tmux` and `dig`, and turns on time sync. Containers skip time sync, because their host does it. If time sync was turned off on purpose, the script asks before it turns it on, and `--defaults` leaves it off. Another time program, such as `chrony`, stays as it is. On RHEL-like systems it also adds EPEL, the extra package source of the Fedora project, as `htop` comes from there. On `dnf` systems it does not install `curl`, as that is there already. If your system does not offer one of `htop`, `unzip`, `jq`, `rsync`, `tmux` or `dig`, the script shows a warning and goes on without it.

| Option | Meaning | Default |
| --- | --- | --- |
| `--timezone <area>/<city>` | The time zone. | The current one |
| `--no-system-update` | Updates and removes no installed packages, and only adds the tools that are missing. See [Without package updates](#without-package-updates). | Off |

## Create User

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/create-user.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/create-user.sh | sudo sh -s -- --verbose
```

```sh
# Take the public SSH keys from a text file on the web
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/create-user.sh | sudo sh -s -- --user <userName> --add-url-public-ssh-keys <urlToPublicKeys>
```

Creates the user, or updates it if it exists. A new user can use `sudo` and read system logs. If an existing user cannot use `sudo` for everything, the script asks before it allows that, and `--defaults` does not. If `sudo` needs a password and the user has none, the script asks for one. If you ran [Harden SSH](#harden-ssh) before, run it again and choose the new user too, or SSH does not let that user in.

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | The user to create or update. It cannot be a name that the system itself uses, such as `www-data`. | The user who ran `sudo`, else the only login user. Required if there is neither |
| `--full-name <fullName>` | The full name of the user's account. It cannot have a colon, a comma or an equals sign. An existing user also gets it. | `<none>`, and an existing name stays |
| `--github-user <githubNameOrUrl>` | The GitHub account for the option below, by name or `github.com` address. | `<none>` |
| `--add-user-public-ssh-keys <existingUserName>` | Also accept the public SSH keys of this existing user. Keys that only run a command, have an end date or are of the old type `ssh-dss` are left out. | `<none>` |
| `--add-github-user-public-ssh-keys` | Also accept the public SSH keys of the `--github-user` account. | Off |
| `--add-url-public-ssh-keys <urlToPublicKeys>` | Also accept the public SSH keys in a text file on the web, one per line. The address must start with `https://` and open without a sign-in. | `<none>` |
| `--add-febkosq8-public-ssh-keys` | Also accept Febkosq8's own public SSH keys, the same ones as the [SSH key setup](../ssh/README.md). Febkosq8 can then log in as this user. | Off |
| `--only-public-ssh-keys <pathToPublicKeys>` | Of the public SSH keys from the options above, add only those that are in this file too. Keys that the user has already stay. | `<none>`, and all keys are added |
| `--add-private-ssh-key <pathToPrivateKey>` | Copies this private SSH key to the user's `~/.ssh`, so the user can sign in to other places, such as GitHub. Repeat it for a key of another type. | `<none>` |
| `--passwordless-sudo` | `sudo` never asks for a password. An existing user who cannot use `sudo` for everything gets that too. | Off, and stays on when it is on already, also by a rule of a cloud image or a group |
| `--no-passwordless-sudo` | `sudo` asks for a password again. Without one, the user cannot use `sudo`. You get a warning if another rule still wins. | Off |

Public keys let someone log in here. The private key lets your user log in elsewhere. The private key is saved under the usual name for its type, such as `id_ed25519`, so there can be one of each type. The script stops if another key has that name.

> [!WARNING]
> Anyone with root on this system can read the private key. With `--passwordless-sudo`, any program this user runs can become root.

Without the option, the script offers to list the private keys in the `~/.ssh` of root and the other login users, by path and public key. If there are none, it says so and does not ask. A key that can log in to this system as root has a note in the list, and you get a warning if you choose it. A key with a passphrase is checked only as far as possible without that passphrase.

> [!CAUTION]
> Whoever owns the GitHub account, or controls the web address when the script runs, decides who can log in. So check them first.

The script reads all chosen sources first. Then it shows one list with every key, and you can untick the ones that you do not want. Enter accepts it. The list has the first and last 15 characters of each key, its comment and its source. A `*` marks a line that starts with options, such as `from=`.

- A key that is in the file now starts ticked, and so does each key of a source that you chose for the first time. A key that is new in a source of an earlier run starts without a tick, as you may have left it out then. The script says how many of those there are.
- A key that is in the file but no longer at its source has `Gone:` in front of the source. With its tick, it stays in the file.
- An unticked key is not added, or goes out of the file, also when it is a line of your own. Before a key goes, the script shows it and asks. The default is no, and that takes you back to the list. If no key would be left that can log in, you get a warning.

With only the options above, it shows a table and does not ask. A key that would go then has a warning and a table of its own. From GitHub and the web, only plain public keys are used. Lines with anything in front of the key are left out.

On a rerun, GitHub, the web address and Febkosq8 start ticked when the file has keys from them. If you untick a source, its keys stay as they are. For the GitHub account, the script suggests the one in the file, or else looks for yours: it runs `ssh -T git@github.com` once for each private key in the `~/.ssh` of root and the login users, and then looks in their Git settings. You can change the suggestion.

All keys that the script adds sit in one block, between `# fus: SSH keys - start` and `# fus: SSH keys - end`. Above each key is a line with its source: the address it was read from, or `User` and a name for a key of another user on this system.

- A rerun replaces only the keys of the sources that you choose. Another GitHub account or address is another source, so the keys of the old one stay until you untick them.
- When a source that you choose has a key that is on a line of your own, that source can manage the key: it moves into the block. If you chose a source in a question, you first get a list to tick which of those keys move. All start ticked, and without a tick your line stays as it is. With only the options, all of them move, and the log says how many.
- A key gets the comment that its source gives it. GitHub gives none, so such a key keeps the comment that it has in the file, such as `laptop`, also on later runs.
- A later run removes a key that moved when its source no longer has it, as for every key in the block.
- Your other lines stay outside of the block, as they are. A line with options, such as `from=`, always stays, and its key is not added again without them.
- Each key is there once: on your own line if it stays there, else with Febkosq8's keys, else with those from an address, from GitHub or from another user.
- The blocks of older versions become this one block on the next run that adds keys.

If a source cannot be read, nothing changes. The log and the file keep the address, so do not use one with a secret in it.

The script does not delete the old default user. To do that, run the command below with the old name, such as `ubuntu`.

> [!CAUTION]
> First log in as the new user from another terminal and check that `sudo` works. Otherwise you can lock yourself out.

```sh
# Delete the old default user
sudo userdel <oldUserName>
```

## Latest Git

**Run** - asks nothing.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/latest-git.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/latest-git.sh | sudo sh -s -- --verbose
```

Installs the newest Git from a source that your system trusts:

| System | Where Git comes from |
| --- | --- |
| Ubuntu | The Git team's own package source, which the script adds. For that it installs `software-properties-common`, which also brings `unattended-upgrades`. That can install security updates by itself |
| Debian | Debian's own backports, which the script adds if they have a newer Git |
| Kali, Fedora | The system's own packages |
| Rocky Linux and other RHEL-like systems | The system's own packages, which can be behind the newest release |
| Arch | The system's own packages. This updates the whole system, because Arch does not support updating one package alone |

| Option | Meaning | Default |
| --- | --- | --- |
| `--uninstall` | Removes that package source instead. See [Machine Setup](#machine-setup) for what stays. | Off |

## Git

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/git.sh | sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/git.sh | sh -s -- --verbose
```

```sh
# Take the name and email from a GitHub account
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/git.sh | sh -s -- --github-user <githubNameOrUrl>
```

```sh
# Import a private GPG key and sign every commit with it
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/git.sh | sh -s -- --git-add-private-gpg-key <pathToPrivateGpgKey>
```

Installs Git if it is missing, and sets your name and email.

| Option | Meaning | Default |
| --- | --- | --- |
| `--github-user <githubNameOrUrl>` | Takes the name and email from this GitHub account, by name or `github.com` address. A hidden email becomes the account's noreply address. | `<none>` |
| `--git-name <gitName>` | The name on your commits. | The GitHub account's with `--github-user`, or else your current Git name, or else the GPG key's. Required without any |
| `--git-email <gitEmail>` | The email on your commits. | The GitHub account's with `--github-user`, or else your current Git email, or else the GPG key's. Required without any |
| `--git-gpg-signing-key <gpgKeyId>` | Signs every commit with this GPG key, which is in your keyring already. | `<none>` |
| `--git-add-private-gpg-key <pathToPrivateGpgKey>` | Imports the private GPG key in this file into your keyring, and signs every commit with it. Installs GnuPG if it is missing. Cannot be used with `--git-gpg-signing-key`. | `<none>` |
| `--git-delete-gpg-key <gpgKeyId>` | Deletes this GPG key, also its private part, from your keyring. Without a copy it is gone for good. If Git signs with it, signing stops. | `<none>` |
| `--git-use-github-ssh` | Uses SSH for every GitHub address, even ones that start with `https://`. | Off |

> [!IMPORTANT]
> With `--git-use-github-ssh`, this system needs an SSH key that GitHub knows.

Without these options, the script offers to import a GitHub profile when Git has no name or email yet. It suggests the account in your Git settings. Without one, it runs `ssh -T git@github.com` once for each private key in your `~/.ssh`, and suggests the account that GitHub names.

`--git-name` and `--git-email` replace what the GitHub account has. An email of the GitHub account that is not in your GPG key is replaced by the one of the key, as GitHub would show signed commits as Unverified.

To make a file with your GPG key, run this where the key is now, and delete the file when you are done:

```sh
# Save one private GPG key in a file that only you can read
(umask 077; gpg --armor --export-secret-keys <gpgKeyId> > <pathToPrivateGpgKey>)
```

A key with a password keeps it. The script never asks for that password, but gpg does when you commit. Over SSH that needs `GPG_TTY`, which the [Shell profile](#shell-profile) settings set.

A signing key or GitHub over SSH from an earlier run stays on when you leave the option out. To stop signing, choose `<none>` when the script asks for the key. It then also asks for each key in the list if it must be deleted. Without a yes it stays. To stop SSH for GitHub addresses, say no when the script asks to keep it. A key that has expired, is revoked or is not made for signing is refused.

Settings of your own stay: `pull.rebase`, `gpg.program` and other short forms for GitHub addresses. A signing key that cannot sign stays too, with a warning, unless you choose another one.

## Tailscale

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/tailscale.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/tailscale.sh | sudo sh -s -- --verbose
```

```sh
# Share a network with your other Tailscale devices
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/tailscale.sh | sudo sh -s -- --tailscale-routes <networkRange>
```

Installs Tailscale, prints a sign-in link and turns on automatic updates. On a device that is signed in already, Tailscale DNS and automatic updates stay off if you turned them off.

| Option | Meaning | Default |
| --- | --- | --- |
| `--tailscale-routes <networkRange>,<networkRange>` | Shares these networks with your other Tailscale devices. | `<none>` |
| `--tailscale-exit-node` | Lets your other devices send all their internet traffic through this one. | Off |
| `--tailscale-accept-routes` | Uses networks that other devices share. | Off |
| `--tailscale-sign-in-later` | Does not wait for the sign-in. Shows the command that signs in later and then applies your settings. | Off |
| `--uninstall` | Removes Tailscale instead, and asks if the sign-in stays. See [Machine Setup](#machine-setup) for what stays. | Off |
| `--delete-data` | With `--uninstall`: also deletes the sign-in, so a later install must sign in again. | Off |

Shared networks and exit nodes also need your approval in the [Tailscale admin console](https://login.tailscale.com/admin/machines).

A sign-in ends after 180 days by default. For a server, open its menu in the admin console and choose **Disable key expiry**.

Settings from an earlier run stay on when you leave the option out. When the script asks, they start ticked. What you untick is turned off.

> [!IMPORTANT]
> A Proxmox container needs `/dev/net/tun` first. In Proxmox, open the container, then **Resources** > **Add** > **Device Passthrough**, and enter `/dev/net/tun`.

## Harden SSH

> [!CAUTION]
> Keep your session open and test from a new terminal, or you can lock yourself out. If your cloud provider has its own firewall, open the port there first, because the script cannot see that one.

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/harden-ssh.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/harden-ssh.sh | sudo sh -s -- --verbose
```

```sh
# Set the port and the user who may log in
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/harden-ssh.sh | sudo sh -s -- --ssh-port <sshPort> --user <userName>
```

```sh
# Let two users log in
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/harden-ssh.sh | sudo sh -s -- --ssh-port <sshPort> --user <userName> --user <userName>
```

```sh
# Put the default SSH settings file of the system back first
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/harden-ssh.sh | sudo sh -s -- --ssh-port <sshPort> --user <userName> --ssh-reset-config
```

Moves SSH to your port, and turns off root logins and password logins, unless you allow them. Only the users you name can log in.

| Option | Meaning | Default |
| --- | --- | --- |
| `--ssh-port <sshPort>` | The SSH port. | The port that a line in the SSH settings sets now. Without one, required with `--defaults` |
| `--user <userName>` | A user who may log in. Repeat the option for more users: `--user <userName> --user <userName>`. | The users in AllowUsers now who have an SSH key. Without any, required with `--defaults`. In the list, the user who ran `sudo` starts ticked too |
| `--ssh-allow-root-login` | Root can log in too, with an SSH key. With `--ssh-allow-password-login`, a password also works. | Off |
| `--ssh-allow-password-login` | Users can log in with a password too. | Off |
| `--ssh-max-login-tries <tryCount>` | How many login tries one connection gets, from 1 to 10. Each key your SSH program offers counts as a try, so raise it if you have many keys. | What you set before, else `3` |
| `--ssh-block-forwarding` | Blocks tunnels, agent forwarding and X11 forwarding. VS Code Remote and ProxyJump through this server need forwarding, so they stop working. | What you set before, else off |
| `--ssh-allow-x11-forwarding` | Lets programs on this server show their windows on your own screen. Cannot be used with `--ssh-block-forwarding`. | What you set before, else off |
| `--ssh-reset-config` | Puts the default `/etc/ssh/sshd_config` of the system back, and saves a dated copy of yours next to it. Not on Fedora and RHEL, as they keep no default file. | Off. Asked if lines in your file can clash |

> [!CAUTION]
> With `--ssh-allow-password-login`, anyone who can reach the SSH port can try passwords.

Root logins and password logins are off by default, also when you run the script again. The port, users, login tries and forwarding start with what is set now, also when you set it by hand, and `--defaults` keeps them. It stops if it cannot tell the port or the users. A user in AllowUsers without an SSH key is named in a warning and cannot log in after this. The script also warns if you can log in now and cannot after this. No option turns forwarding settings off again, so use the questions for that.

A user whom `DenyUsers` refuses by name stays out. For other lines that refuse users and that this run would drop, such as `AllowGroups`, `--defaults` stops and names them, and the questions start with no user ticked.

The script stops before changing anything if a user has no SSH key, if a firewall on the system blocks the port, or if another program uses the port already, on IPv4 or IPv6. A key with an end date, or one that only runs a command, does not count. With `--ssh-allow-password-login`, a user with a password needs no key.

It also stops, with the old settings in place, if other SSH settings would keep a user out or let in more users, and names the lines to look at. If SSH does not come back on the new port, on every address where it should listen, or if you stop the script before that, it puts the old settings back, also after a reset. A port that it allowed in SELinux goes again too. The dated copy of `sshd_config` stays. If the SSH socket of systemd does not follow the new port, as on Debian, the script turns it off, and SSH runs as a normal service.

If you changed `/etc/ssh/sshd_config` by hand, your lines can clash with the new settings. The script then shows them in a table and asks if it should put the default file back. A reset removes all of them, also a `Match` block or a `ListenAddress` that you want to keep. The port, users, login tries and forwarding are carried over. Without your `ListenAddress`, SSH may listen on every address, so the script warns about that. Files of others in `/etc/ssh/sshd_config.d` never change.

After you change the port, run [Firewall](#firewall) and [Fail2Ban](#fail2ban) again if you use them.

The settings are in `/etc/ssh/sshd_config.d/00-harden-ssh.conf`. A reset is the only thing that changes `/etc/ssh/sshd_config`.

## Firewall

> [!CAUTION]
> Keep your session open and test SSH from a new terminal. The wrong interface can lock you out.

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/firewall.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/firewall.sh | sudo sh -s -- --verbose
```

```sh
# Also open the ports of a web server
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/firewall.sh | sudo sh -s -- --firewall-allow-ports 80,443
```

Installs UFW, blocks incoming traffic and allows SSH. It reads the port from SSH itself, so run it after you change the port. On a new machine it allows SSH on the main network interface, and on Tailscale if that is installed. If UFW is on already, it keeps the SSH rules of now, also when none lets SSH in. On RHEL-like systems such as Rocky Linux, the script also adds EPEL, the extra package source of the Fedora project, because UFW comes from there.

| Option | Meaning | Default |
| --- | --- | --- |
| `--firewall-interface <interfaceName>` | Allow SSH on this interface instead. Repeat it for more. | What is open now. If UFW is off and has no SSH rule: the main network interface, and `tailscale0` if Tailscale is installed |
| `--firewall-allow-ports <port>,<port>` | Also opens these ports, such as `80,443,51820/udp`. A port is TCP, or UDP with `/udp` behind it. They open on the same interfaces as SSH, or on the main one when SSH has none. | The ports of an earlier run |
| `--firewall-forward-tailscale` | Adds an allow rule that lets Tailscale devices through the firewall. Only needed when Tailscale's own firewall rules are off and this device shares networks or is an exit node. Only then does the script ask about it. | As it is now, or else off |

Running it again keeps what is open now, also with `--defaults`. If you moved SSH to another port, run it again. The new port opens on the same interfaces, and the old one closes. Your own UFW rules always stay, and the script names them. Only the rule `allow SSH`, which the UFW package of Fedora and EPEL brings, goes right after a fresh install. Outgoing traffic is allowed, unless you set it to deny or reject. Incoming traffic that you set to reject becomes deny, with a warning. An SSH rule of your own for some addresses only stays the only one, unless you tick an interface.

To change what is open:

| Change | How |
| --- | --- |
| Allow SSH on Tailscale that you added later | Tick `tailscale0`, or name every interface you want with `--firewall-interface` |
| Close SSH on an interface | Untick it, or name only the ones you want with `--firewall-interface` |
| Close an extra port | Name only the ports to keep with `--firewall-allow-ports` |
| Close all extra ports | Answer `none` when the script asks for the ports |

If UFW is off, the script names the programs that would lose their port and asks before it turns UFW on. Without questions it turns UFW on and shows them as a warning. It never turns UFW on if that would close an SSH login of now. It stops and names the rule to remove or the option to use.

Allow any other service you use on another interface, such as the Proxmox dashboard, before you run this. For example:

```sh
# Allow the Proxmox dashboard
sudo ufw allow in on vmbr0 to any port 8006 proto tcp comment 'Proxmox dashboard'
```

> [!WARNING]
> UFW does not block ports that Docker containers publish.

## Fail2Ban

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/fail2ban.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/fail2ban.sh | sudo sh -s -- --verbose
```

```sh
# Never ban an address or range of your own
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/fail2ban.sh | sudo sh -s -- --fail2ban-never-ban <addressOrRange>
```

Bans an address after too many failed SSH logins. By default that is one hour, after three failed logins. Only failed logins within 10 minutes count together, or within the time that you set in Fail2Ban yourself. It reads the port from SSH, so run it again if you change the port. On RHEL-like systems, the script also adds the package source EPEL, because Fail2Ban comes from there.

| Option | Meaning | Default |
| --- | --- | --- |
| `--fail2ban-never-ban <addressOrRange>` | Never ban this address or range, such as `192.168.1.0/24`. Repeat it for more. | What is set now, else `<none>` |
| `--fail2ban-never-ban-tailscale` | Never ban Tailscale devices: `100.64.0.0/10` and `fd7a:115c:a1e0::/48`. They can then try to log in as often as they want. The script asks about it only when Tailscale is installed. | What you chose before, else off |
| `--no-fail2ban-never-ban-tailscale` | Tailscale devices can be banned again. | Off |
| `--fail2ban-ban-after-failed-logins <failedLoginCount>` | Ban after this many failed logins. | What you set before, else `3` |
| `--fail2ban-ban-duration <banDuration>` | How long a ban lasts, such as `30m`, `1h` or `7d`. | What you set before, else `1h` |
| `--uninstall` | Removes Fail2Ban instead. See [Machine Setup](#machine-setup) for what stays. | Off |

The settings start with what Fail2Ban uses now, also from your own `jail.local`, and `--defaults` keeps them. A value that the script does not take, such as a ban without an end or a host name, stays as it is.

Only addresses that you choose are on the list to never ban. Logins from this computer to itself over `127.0.0.1` or `::1` are not banned either, as Fail2Ban skips those by itself. Versions before 1.11.0 always put `127.0.0.1/8`, `::1` and the Tailscale range `100.64.0.0/10` on that list. The next run takes them off, unless they are in your own Fail2Ban files. When the list is empty or the same as in your own files, the script does not write it, so your files count.

> [!NOTE]
> [Harden SSH](#harden-ssh) also makes SSH end a connection after 3 wrong tries, or the number you set there. That is a separate limit, and it bans no one.

## Shell Profile

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/shell-profile.sh | sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/shell-profile.sh | sh -s -- --verbose
```

```sh
# Install zsh and make it the default shell
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/shell-profile.sh | sh -s -- --default-zsh
```

Adds the [Bash settings](./bashrc.bash) to `~/.bashrc`: longer history, Vim as the editor, GPG passwords asked in the terminal, and short commands such as `aup`. `aup` updates all packages and apps and cleans up, on any system with apt, dnf, pacman or Homebrew. It asks nothing except your sudo password, and never restarts the machine. The settings sit in a marked block, and running the script again replaces only that block.

| Option | Meaning | Default |
| --- | --- | --- |
| `--zsh` | Also installs zsh and adds the [zsh settings](./zshrc.zsh) to `~/.zshrc`. | Off |
| `--default-zsh` | Does the same, and makes zsh your default shell. | Off |
| `--bash-clear-old-settings` | Clears your own lines in `~/.bashrc`. | Off |
| `--zsh-clear-old-settings` | Sets up zsh too, and clears your own lines in `~/.zshrc`. | Off |
| `--uninstall` | Takes our settings out of both files instead. See [Machine Setup](#machine-setup) for what stays. | Off |

The first time that our settings go into a `~/.bashrc` or `~/.zshrc` with lines of your own, the script asks if those stay. A no clears them, and the old file is saved next to it, with the time in its name. Lines from the default file of your system, in `/etc/skel`, do not count as your own, and a clear puts that file back. If your own lines loaded nvm or pnpm, the block of the Node.js script takes their place. With `--defaults` they stay.

Running the script again updates the settings for zsh too, if they are there. If you say no to zsh then, it asks if they must leave `~/.zshrc`. If your old block loaded nvm or pnpm, the block of the Node.js script is added, so they keep working. When a block changes, your old file is first saved next to it, with the time in its name.

zsh gets two plugins, for suggestions and colors: [zsh-autosuggestions](https://github.com/zsh-users/zsh-autosuggestions) and [zsh-syntax-highlighting](https://github.com/zsh-users/zsh-syntax-highlighting). They come from the packages of your system. RHEL-like systems have them only in EPEL for version 9, and not at all for version 10.

A plugin without a package comes from its makers on GitHub, which needs `git`. The script takes one fixed version and checks its full commit hash before it uses it. The files go in `~/.local/share/febkosq8-utils-scripts/zsh-plugins`. When a later run finds a package, that one is used and the copy is removed. If a plugin cannot be added, the script shows a warning, and zsh works without it.

## Docker

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/docker.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/docker.sh | sudo sh -s -- --verbose
```

```sh
# Let a user run Docker without sudo
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/docker.sh | sudo sh -s -- --user <userName>
```

Installs and starts Docker. The script lists the users of this machine, and the ones who can run Docker without `sudo` are ticked. When you untick one, it asks if that must be taken away. `--user` and `--defaults` never take it from anyone.

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | Lets this user run Docker without `sudo`. | `<none>` |
| `--uninstall` | Removes Docker instead, and asks if its data stays. See [Machine Setup](#machine-setup) for what stays. | Off |
| `--delete-data` | With `--uninstall`: also deletes all images, containers and volumes of Docker and its containerd, for good. A volume can hold a database. A folder that is a link or has something mounted in it stays, with a warning. | Off |

> [!WARNING]
> Running Docker without `sudo` gives this user the same power as root.

## Node.js

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/node.sh | sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/node.sh | sh -s -- --verbose
```

```sh
# Also install pnpm and PM2
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/node.sh | sh -s -- --pnpm --pm2
```

Installs nvm and Node.js for your user. The version is the default one you have now in nvm, or else the newest long-term version. A marked block in `~/.bashrc`, and in `~/.zshrc` when zsh is installed or that file is there, loads nvm. Running the script again replaces only that block. Each run also updates npm to the newest version that works with this Node.js version, and nvm if it is older than the one this script installs. If Node.js needs the system package `libatomic` and it is missing, the script installs it with `sudo`. `--pm2` needs `sudo` too, and so does `--uninstall` when PM2 starts at boot. Without it, the script stops.

> [!IMPORTANT]
> If you use zsh, run this after [Shell Profile](#shell-profile).

If Node.js is here from another source, such as apt, the script names it and asks before it installs a second one. With `--defaults` it only warns. pnpm from its own installer stays as it is.

Each Node.js version has its own global npm packages. So the script shows the ones you have now, and installs their newest versions in the new Node.js version. Global packages of pnpm are updated too. Old Node.js versions stay. If PM2 starts at boot, it is set to use the new version, and the script shows how to move your running apps.

If pnpm came from npm, or PM2 starts at boot, the script asks if it must be updated. After a no, it asks if it must be uninstalled. Without a yes it stays.

> [!WARNING]
> Only pnpm and packages whose files match the npm registry come along. Linked packages and those from git or a file are named, so you can add them again yourself.

| Option | Meaning | Default |
| --- | --- | --- |
| `--node-version <nodeVersion>` | Installs this Node.js version instead, such as `26`. | The one you have now, else `lts/*` |
| `--node-skip-global-packages` | Does not bring your global packages along or update them. | Off |
| `--pnpm` | Also installs pnpm. | Off |
| `--pm2` | Also installs PM2 and starts it at boot. Run `pm2 save` after you start your apps. | Off |
| `--uninstall` | Removes nvm and all its Node.js versions instead, and asks if the packages of pnpm stay. See [Machine Setup](#machine-setup) for what stays. | Off |
| `--delete-data` | With `--uninstall`: also deletes `~/.local/share/pnpm`, with the packages of pnpm, and pnpm too if it is in there. A folder that is a link or has something mounted in it stays, with a warning. | Off |

## Cloudflared

**Run** - asks nothing.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/cloudflared.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/cloudflared.sh | sudo sh -s -- --verbose
```

Installs the program only. To sign in and make a tunnel, run `cloudflared tunnel login`.

| Option | Meaning | Default |
| --- | --- | --- |
| `--uninstall` | Removes cloudflared instead, and asks if its data stays. See [Machine Setup](#machine-setup) for what stays. | Off |
| `--delete-data` | With `--uninstall`: also deletes the sign-in and the tunnel settings, for good: `/etc/cloudflared`, and `~/.cloudflared` of root and of you. | Off |

## Login Messages

**Run** - asks nothing.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/login-messages.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/login-messages.sh | sudo sh -s -- --verbose
```

Shows a [warning banner](./login-banner.txt) before login, and a [summary](./login-summary.sh) of the system and its recent alerts after login. The script keeps a dated copy of a banner or an `/etc/ssh/sshrc` that it replaces. If a user may not read a log, the summary says so for that log. For each alert it names a command to look at it: a short one such as `ssh-review` when you have the settings of [Shell Profile](#shell-profile), or else one that the system has.

| Option | Meaning | Default |
| --- | --- | --- |
| `--uninstall` | Removes the banner and the summary instead. See [Machine Setup](#machine-setup) for what stays. | Off |

## VS Code Tunnel

**Interactive mode** - asks you to sign in.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/vscode-tunnel.sh | sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/vscode-tunnel.sh | sh -s -- --verbose
```

```sh
# Install it now and sign in later
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/vscode-tunnel.sh | sh -s -- --vscode-tunnel-sign-in-later
```

Sets up a [VS Code Tunnel](https://code.visualstudio.com/docs/remote/tunnels), so you can open this computer in VS Code or a browser from anywhere. It installs only Microsoft's small program for tunnels, not the editor, as `~/.local/bin/code`. The download must match Microsoft's SHA-256 checksum. A VS Code that is already installed stays as it is.

You sign in with GitHub or Microsoft, and answer Microsoft's licence question yourself. The tunnel then runs as a service of your user and starts with the computer, also when you are not logged in. A tunnel you had before keeps its name. A new one gets the host name, up to 20 characters. If the tunnel already runs, the script changes nothing. Without a terminal, it only installs the program and shows the commands for the rest.

| Option | Meaning | Default |
| --- | --- | --- |
| `--vscode-tunnel-sign-in-later` | Only installs the program. Shows the commands that sign in and start the tunnel later. | Off |
| `--uninstall` | Removes the tunnel instead, and asks if its settings stay. See [Machine Setup](#machine-setup) for what stays. | Off |
| `--delete-data` | With `--uninstall`: also deletes the settings in `~/.vscode/cli`, or in the folder that `VSCODE_CLI_DATA_DIR` names. That one stays when it has other files in it. | Off |

> [!WARNING]
> Whoever gets into your GitHub or Microsoft account can open this computer as your user through the tunnel.

## Remote Desktop

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/remote-desktop.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/remote-desktop.sh | sudo sh -s -- --verbose
```

```sh
# Open an Xfce desktop to your Tailscale devices only
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/remote-desktop.sh | sudo sh -s -- --user <userName> --remote-desktop-session xfce --remote-desktop-interface tailscale0
```

Installs xRDP on `apt` and `dnf` systems, so you can open a new desktop session with Remote Desktop on port 3389. The desktop itself must already be installed. Running it again with another interface removes the old firewall rule. On RHEL-like systems, the script also adds the package source EPEL, because xRDP comes from there.

It does not work on Arch, which has xRDP only in the AUR. Arch does not check those packages, so the script stops there without changes. GNOME works up to version 48, because newer ones have no session that xRDP can open. Use Xfce there.

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | The user who opens the desktop. | `<none>`, required |
| `--remote-desktop-session <desktopName>` | `xfce`, `gnome` or `kde`. | The desktop in `.xsession`, else required |
| `--remote-desktop-interface <interfaceName>` | The only network interface that may connect. | The interface where port 3389 is open now, else required |
| `--uninstall` | Removes xRDP instead, and needs no other option. See [Machine Setup](#machine-setup) for what stays. | Off |

> [!WARNING]
> Everyone on the network you pick sees the login screen, so `tailscale0` is the safest choice.

The script stops if the firewall is off, because xRDP listens on every interface.

## Quiet Messages

**Run** - asks nothing.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/quiet-messages.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/quiet-messages.sh | sudo sh -s -- --verbose
```

Hides the welcome text of the system at SSH login, such as `Welcome to Ubuntu`. On Arch this also hides it when you log in at the machine itself. On Ubuntu it also hides the Ubuntu Pro news that `apt` shows. The other systems have no such news.

| Option | Meaning | Default |
| --- | --- | --- |
| `--uninstall` | Shows the welcome text and the news again instead. See [Machine Setup](#machine-setup) for what stays. | Off |

## Automatic Updates

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/auto-updates.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/auto-updates.sh | sudo sh -s -- --verbose
```

```sh
# Restart at half past four at night
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/auto-updates.sh | sudo sh -s -- --auto-updates-reboot-at 04:30
```

```sh
# Restart one hour after the update has finished
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/auto-updates.sh | sudo sh -s -- --auto-updates-reboot-after 60
```

```sh
# Never restart by itself
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/auto-updates.sh | sudo sh -s -- --auto-updates-no-reboot
```

Installs updates every day at 03:00, in the system's time zone. It starts at a random moment up to 15 minutes later, so not all your systems start at the same time. On `apt` systems, the package list is updated at 02:00. If the system was off then, it updates when it is on again. Running this script starts no update.

What is set on the system already stays, also when you set it by hand: the update time, the restart, only security updates, and packages that are not removed. An option wins.

| Option | Meaning | Default |
| --- | --- | --- |
| `--auto-updates-reboot-after <minuteCount>` | Restarts the system this many minutes after the update has finished, from 1 to 1440, only when an update needs it. | What is set now, else `20` |
| `--auto-updates-reboot-at <hour>:<minute>` | Restarts the system at this time instead, such as `03:45`, only when an update needs it. | What is set now, else not used |
| `--auto-updates-no-reboot` | Never restarts the system by itself. | What is set now, else off |
| `--uninstall` | Removes our settings instead. Security updates can then stop installing by themselves. See [Machine Setup](#machine-setup) for what stays. | Off |

Use only one of the first three options.

> [!WARNING]
> Unless you set something else, the system restarts by itself 20 minutes after the update has finished, only when an update needs it. All apps then stop for a short time. To stop a planned restart, run `sudo shutdown -c`.

An update that runs in the day, such as after the system was off at night, also restarts the system in the day. With `--auto-updates-reboot-at`, it waits for the next time you gave.

It never restarts when no update needs it. Each system uses its own way:

| System | What installs the updates | Settings |
| --- | --- | --- |
| `apt` | `unattended-upgrades` | `/etc/apt/apt.conf.d/52auto-updates`. The script keeps a dated copy of a file that is not from it |
| `dnf` | `dnf-automatic` | `/etc/dnf/automatic.conf`. Mail settings stay. The script keeps a dated copy of a file that is not from it, also of the one that came with the package |
| `pacman` | A service of this script, `auto-updates` | `/etc/systemd/system/auto-updates.service` |

On `apt` systems, only the system's own packages update by themselves. Packages from added sources, such as Docker, Cloudflared or the Git team's Git, do not. For those, run `sudo apt update && sudo apt upgrade` now and then.

On Arch, updates sometimes need a step by hand, so read the [Arch news](https://archlinux.org/news/) now and then. There, only a new kernel leads to a restart.
