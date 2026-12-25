# <--Febkosq8 .zshrc - start-->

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

# Plugins. Their folder depends on the Linux system.
for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  for folder in /usr/share /usr/share/zsh/plugins; do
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

# Update everything
if command -v apt >/dev/null 2>&1; then
  alias aup='sudo apt update && sudo apt full-upgrade -y && sudo apt autoremove -y'
elif command -v dnf >/dev/null 2>&1; then
  alias aup='sudo dnf upgrade --refresh -y && sudo dnf autoremove -y'
elif command -v pacman >/dev/null 2>&1; then
  alias aup='sudo pacman -Syu'
fi

# Aliases
alias clearhist='cat /dev/null > ~/.zsh_history && fc -p ~/.zsh_history && echo "Shell history cleared."'
alias loginsummary='LOGIN_SUMMARY_FORCE=1 sh /etc/ssh/sshrc'
alias sshreview='sudo journalctl -u ssh -u sshd --since "24 hours ago" --no-pager | grep -Ei "failed|invalid|refused" || echo "No SSH review entries found."'
alias fail2banreview='sudo journalctl -u fail2ban --since "24 hours ago" --no-pager | grep -Ei "ban|unban" || echo "No Fail2Ban review entries found."'
alias ufwreview='sudo journalctl -k --since "24 hours ago" --no-pager | grep -Ei "ufw.*(block|deny|reject)" || echo "No UFW review entries found."'
alias upgradereview='sudo journalctl -u unattended-upgrades --since "24 hours ago" --no-pager | grep -Ei "error|warning|failed" || echo "No unattended-upgrades review entries found."'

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

# <--Febkosq8 .zshrc - end-->
