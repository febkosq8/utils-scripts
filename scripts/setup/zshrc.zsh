# fus: .zshrc settings - start
# Managed by fus: https://github.com/febkosq8/utils-scripts
# Manual changes between the start and end line will be lost at the next sync run.

# Load time. The clock starts here and stops right before the first prompt, so blocks added later in this file count too.
if [[ -o interactive ]]; then
  zmodload zsh/datetime
  typeset -gF load_start=EPOCHREALTIME
fi

# Locale. Category overrides are cleared so a missing one does not break tools such as manpath.
if locale -a 2>/dev/null | grep -qi '^en_US.utf-\?8$'; then
  export LANG="en_US.UTF-8"
else
  export LANG="C.UTF-8"
fi
unset LANGUAGE LC_ALL LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME LC_ADDRESS LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION

# Command history
HISTFILE="$HOME/.zsh_history"
HISTSIZE=5000
SAVEHIST=10000
setopt HIST_IGNORE_ALL_DUPS HIST_IGNORE_SPACE HIST_SAVE_NO_DUPS SHARE_HISTORY EXTENDED_HISTORY

# Editor
export EDITOR=vim
export VISUAL=vim
export SYSTEMD_EDITOR=vim

# GPG asks for the password of a key in this terminal, such as for a signed commit over SSH.
if [ -t 0 ]; then
  GPG_TTY=$(tty)
  export GPG_TTY
fi

# Completion
autoload -Uz compinit
zmodload zsh/complist 2>/dev/null
compinit
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'

# Keys. Emacs keys stay on although the editor is vim. The up and down arrows find commands that start with the typed text.
bindkey -e
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
for key in '^[[A' '^[OA'; do bindkey "$key" up-line-or-beginning-search; done
for key in '^[[B' '^[OB'; do bindkey "$key" down-line-or-beginning-search; done
unset key

# A folder name alone opens that folder. File lists have colours.
setopt AUTO_CD
alias ls='ls --color=auto'

# Plugins. Their folder depends on the Linux system. The last one is for a plugin that shell-profile.sh got from GitHub.
for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  for folder in /usr/share /usr/share/zsh/plugins "$HOME/.local/share/febkosq8-utils-scripts/zsh-plugins"; do
    if [ -f "$folder/$plugin/$plugin.zsh" ]; then
      . "$folder/$plugin/$plugin.zsh"
      break
    fi
  done
done
unset plugin folder

# Prompt. Shows the git branch and the last error number. The name is red for root, and the host is red over SSH.
autoload -Uz vcs_info add-zsh-hook
setopt PROMPT_SUBST
zstyle ':vcs_info:*' enable git
zstyle ':vcs_info:git:*' formats ' %F{yellow}‹%b›%f'
zstyle ':vcs_info:git:*' actionformats ' %F{yellow}‹%b|%a›%f'
add-zsh-hook precmd vcs_info
if [ -n "$SSH_CONNECTION" ]; then
  prompt_host='%F{red}%M%f'
else
  prompt_host='%F{green}%m%f'
fi
PROMPT='╭─%(!.%F{red}.%F{green})%n%f%F{cyan}@%f'"$prompt_host"' %B%F{blue}%~%f%b${vcs_info_msg_0_}
╰─%(!.%F{red}➤%f.➤) '
RPROMPT='%(?..%F{red}%? ↵%f)'
unset prompt_host

# Upkeep: update everything, then clean up. It asks nothing and never restarts. On Arch the old package files stay, so you can go back.
# An alias of that name from an older version would break the function.
unalias aup 2>/dev/null
aup() {
  local tool='' orphans='' failed=''
  local -a root=() apt=()
  [ "$(id -u)" -eq 0 ] || root=(sudo)
  apt=("${root[@]}" env DEBIAN_FRONTEND=noninteractive apt -y -o 'Dpkg::Options::=--force-confdef' -o 'Dpkg::Options::=--force-confold')
  for tool in apt dnf pacman brew none; do
    command -v "$tool" >/dev/null 2>&1 && break
  done
  [ "$tool" = none ] || echo ">>> Updating the packages with '$tool'"
  case $tool in
    apt) "${apt[@]}" update && "${apt[@]}" full-upgrade ;;
    dnf) "${root[@]}" dnf upgrade --refresh -y ;;
    pacman) "${root[@]}" pacman -Syu --noconfirm ;;
    brew) brew update && env HOMEBREW_NO_ASK=1 brew upgrade ;;
    *) echo "No apt, dnf, pacman or brew found." >&2; false ;;
  esac || failed=", 'package update'"
  if [ -z "$failed" ]; then
    echo ">>> Cleaning up"
    case $tool in
      apt) "${apt[@]}" autoremove ;;
      dnf) "${root[@]}" dnf autoremove -y ;;
      pacman) orphans=$(pacman -Qdtq); [ -z "$orphans" ] || echo "$orphans" | xargs "${root[@]}" pacman -Rs --noconfirm ;;
      brew) brew autoremove ;;
    esac || failed="$failed, 'unused packages'"
    case $tool in
      apt) "${apt[@]}" autoclean ;;
      dnf) "${root[@]}" dnf clean packages ;;
      brew) brew cleanup ;;
    esac || failed="$failed, 'old package files'"
  fi
  if command -v snap >/dev/null 2>&1; then
    echo ">>> Updating the snap apps"
    "${root[@]}" snap refresh || failed="$failed, 'snap'"
  fi
  if command -v flatpak >/dev/null 2>&1; then
    echo ">>> Updating the flatpak apps"
    { flatpak update -y --noninteractive && flatpak uninstall --unused -y --noninteractive; } || failed="$failed, 'flatpak'"
  fi
  # On Arch, a new kernel removes the files of the running one.
  if [ -f /var/run/reboot-required ] || { [ "$tool" = pacman ] && [ -d /usr/lib/modules ] && [ ! -d "/usr/lib/modules/$(uname -r)" ]; } || { [ "$tool" = dnf ] && "${root[@]}" env LC_ALL=C dnf -y needs-restarting -r 2>/dev/null | grep -q 'Reboot is required'; }; then
    echo ">>> A restart is needed"
  fi
  [ -z "$failed" ] || { echo ">>> Failed: ${failed#, }" >&2; return 1; }
  echo ">>> Done"
}

# Aliases
alias clear-hist='cat /dev/null > ~/.zsh_history && fc -p ~/.zsh_history && echo "Shell history cleared."'
alias login-summary='LOGIN_SUMMARY_FORCE=1 sh /etc/ssh/sshrc'
alias ssh-review='review_log SSH "failed|invalid|refused" /dev/null -u ssh -u sshd'
alias fail2ban-review='review_log Fail2Ban "\] (un)?ban " /var/log/fail2ban.log -u fail2ban'
alias ufw-review='review_log UFW "ufw.*(block|deny|reject)" /dev/null -k'
alias upgrade-review='review_log "automatic update" "(^|[^a-z0-9-])(errors?|warnings?|critical|failed)([^a-z0-9-]|\$)" /var/log/unattended-upgrades/unattended-upgrades.log -u apt-daily-upgrade -u dnf-automatic -u dnf5-automatic -u auto-updates'

# Usage: review_log NAME PATTERN LOG_FILE JOURNALCTL_OPTIONS... Shows the lines of the last 24 hours that match, from the journal, and
# from LOG_FILE and the file before it when they exist. Fail2Ban and unattended-upgrades write to files of their own.
review_log() {
  local name=$1 pattern=$2 file=$3 since lines more part
  shift 3
  since=$(date -d '24 hours ago' '+%Y-%m-%d %H:%M:%S')
  lines=$(sudo journalctl "$@" --since '24 hours ago' --no-pager) || { echo "Could not read the $name log." >&2; return 1; }
  for part in "$file.1" "$file"; do
    sudo test -f "$part" || continue
    more=$(sudo awk -v since="$since" '/^[0-9]/ && $0 >= since' "$part") || { echo "Could not read '$part'." >&2; return 1; }
    lines="$lines"$'\n'"$more"
  done
  printf '%s\n' "$lines" | grep -Ei "$pattern" || echo "No $name review entries found."
}

# Loaded message. Shown once, right before the first prompt, then it removes itself.
if [[ -o interactive ]]; then
  show_load_time() {
    local -i ms=$(( (EPOCHREALTIME - load_start) * 1000 ))
    local color=green
    (( ms >= 500 )) && color=yellow
    (( ms >= 1500 )) && color=red
    print -P ">>> .zshrc loaded in %B%F{$color}$ms ms%f%b"
    add-zsh-hook -d precmd show_load_time
    unset load_start
    unfunction show_load_time
  }
  autoload -Uz add-zsh-hook
  add-zsh-hook precmd show_load_time
fi

# fus: .zshrc settings - end
