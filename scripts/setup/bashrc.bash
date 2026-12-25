# <--Febkosq8 .bashrc - start-->

# Load time. The clock starts here and stops right before the first prompt, so blocks added later in this file count too.
if [[ $- == *i* ]]; then
  load_start=${EPOCHREALTIME//[^0-9]/}
fi

# Locale. Category overrides are cleared so a missing one does not break tools such as manpath.
if locale -a 2>/dev/null | grep -qi '^en_US.utf-\?8$'; then
  export LANG="en_US.UTF-8"
else
  export LANG="C.UTF-8"
fi
unset LANGUAGE LC_ALL LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME LC_ADDRESS LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION

# Command history
export HISTCONTROL=ignoreboth
export HISTSIZE=5000
export HISTFILESIZE=10000
export HISTTIMEFORMAT="%F %T "
export PROMPT_COMMAND='history -a; history -c; history -r'
shopt -s cmdhist
shopt -s histappend

# Editor
export EDITOR=vim
export VISUAL=vim
export SYSTEMD_EDITOR=vim

# Update everything
if command -v apt >/dev/null 2>&1; then
  alias aup='sudo apt update && sudo apt full-upgrade -y && sudo apt autoremove -y'
elif command -v dnf >/dev/null 2>&1; then
  alias aup='sudo dnf upgrade --refresh -y && sudo dnf autoremove -y'
elif command -v pacman >/dev/null 2>&1; then
  alias aup='sudo pacman -Syu'
fi

# Aliases
alias clearhist='cat /dev/null > ~/.bash_history && history -c && echo "Shell history cleared."'
alias loginsummary='LOGIN_SUMMARY_FORCE=1 sh /etc/ssh/sshrc'
alias sshreview='sudo journalctl -u ssh -u sshd --since "24 hours ago" --no-pager | grep -Ei "failed|invalid|refused" || echo "No SSH review entries found."'
alias fail2banreview='sudo journalctl -u fail2ban --since "24 hours ago" --no-pager | grep -Ei "ban|unban" || echo "No Fail2Ban review entries found."'
alias ufwreview='sudo journalctl -k --since "24 hours ago" --no-pager | grep -Ei "ufw.*(block|deny|reject)" || echo "No UFW review entries found."'
alias upgradereview='sudo journalctl -u unattended-upgrades --since "24 hours ago" --no-pager | grep -Ei "error|warning|failed" || echo "No unattended-upgrades review entries found."'

# Loaded message. Shown once, right before the first prompt, then it removes itself.
if [[ $- == *i* ]]; then
  show_load_time() {
    local code=$? now=${EPOCHREALTIME//[^0-9]/} color=32 ms i
    if [ -n "$load_start" ] && [ -n "$now" ]; then
      ms=$(( (now - load_start) / 1000 ))
      [ "$ms" -ge 500 ] && color=33
      [ "$ms" -ge 1500 ] && color=31
      printf '>>> .bashrc loaded in \033[1;%sm%s ms\033[0m\n' "$color" "$ms"
    else
      echo ">>> .bashrc loaded"
    fi
    PROMPT_COMMAND=${PROMPT_COMMAND//show_load_time; /}
    for i in "${!PROMPT_COMMAND[@]}"; do
      [ "$i" = 0 ] || PROMPT_COMMAND[i]=${PROMPT_COMMAND[i]//show_load_time; /}
    done
    unset load_start
    unset -f show_load_time
    return "$code"
  }
  PROMPT_COMMAND="show_load_time; $PROMPT_COMMAND"
fi

# <--Febkosq8 .bashrc - end-->
