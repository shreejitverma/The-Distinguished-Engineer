# shellcheck shell=zsh
# session.zsh: sourced by the interactive `zsh -f -i` that pty.zsh starts inside a pseudo-terminal.
# It turns on the real completion system and adds one widget that records the line buffer,
# so the lab never has to parse terminal output.
PS1='LAB> '
PS2=
PROMPT_EOL_MARK=
setopt no_beep
HISTFILE=
LISTMAX=0
fpath=("$LABDIR/comp" $fpath)
autoload -Uz compinit
compinit -u -d "$LABTMP/zcompdump"
case ${LABSTYLE-} in
  ci) zstyle ':completion:*' matcher-list '' 'm:{a-zA-Z}={A-Za-z}' ;;
  tag-fruit) zstyle ':completion:*:*:labalt:*' tag-order 'fruit' ;;
  tag-veg-only) zstyle ':completion:*:*:labalt:*' tag-order 'veg' - ;;
  tag-veg-first) zstyle ':completion:*:*:labalt:*' tag-order 'veg' ;;
  none) ;;
  *)
    print -u2 "session.zsh: unknown LABSTYLE $LABSTYLE"
    return 1
    ;;
esac
dumpbuf() {
  print -r -- "OUTER xtrace=${options[xtrace]} shwordsplit=${options[shwordsplit]} extendedglob=${options[extendedglob]}" >>"$LABOUT"
  print -r -- "BUF[$BUFFER] CUR[$CURSOR]" >>"$LABOUT"
}
zle -N dumpbuf
bindkey '^K' dumpbuf
if [ -n "${LABBASH-}" ]; then
  autoload -Uz bashcompinit
  bashcompinit
  source "$LABDIR/bashcomp/labbash.bash"
fi
print -r -- READY >>"$LABOUT"
