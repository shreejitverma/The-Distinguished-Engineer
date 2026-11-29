#!/bin/sh
# hooks-probe.sh - observe the hook facilities that Atuin's shell plugins build on.
#
# usage:
#   hooks-probe.sh zsh-hooks DIR   feed commands to an interactive zsh and print its preexec/precmd log
#   hooks-probe.sh bash-debug DIR  feed commands to an interactive bash and print its DEBUG trap and PROMPT_COMMAND log
#   hooks-probe.sh epoch           print whether EPOCHREALTIME exists in bash and zsh
#   hooks-probe.sh duration        compute a duration from two fixed EPOCHREALTIME strings the way the plugins do
#
# DIR must already exist; the probe writes its rc files and logs there.
# The probe itself runs under the shell the lab is testing, and starts zsh and bash as subjects.

fail() {
  printf 'hooks-probe: %s\n' "$*" >&2
  exit 2
}

need() {
  command -v "$1" >/dev/null 2>&1 || {
    printf 'hooks-probe: %s not found\n' "$1" >&2
    exit 127
  }
}

zsh_hooks() {
  need zsh
  mkdir -p "$1/zd"
  # The first precmd hook runs a command before the second one reads its status.
  cat >"$1/zd/.zshrc" <<'RC'
autoload -U add-zsh-hook
PROMPT='' RPROMPT=''
setopt interactive_comments
_clobber() { : clobber; }
_pre() { print -r -- "pre $1" >>"$PROBE_LOG"; }
_post() { print -r -- "post $?" >>"$PROBE_LOG"; }
add-zsh-hook preexec _pre
add-zsh-hook precmd _clobber
add-zsh-hook precmd _post
RC
  : >"$1/zsh.log"
  printf '%s\n' 'false' 'alias ll=true' 'll' '# note' '(exit 7)' \
    | PROBE_LOG="$1/zsh.log" ZDOTDIR="$1/zd" zsh -d -i >/dev/null 2>&1
  cat "$1/zsh.log"
}

bash_debug() {
  need bash
  cat >"$1/bash-rc" <<'RC'
PS1=''
_dbg() { echo "debug $BASH_COMMAND" >>"$PROBE_LOG"; }
_pc() { local e=$?; echo "prompt $e" >>"$PROBE_LOG"; }
PROMPT_COMMAND=_pc
trap _dbg DEBUG
RC
  : >"$1/bash.log"
  printf '%s\n' 'false' 'echo hi' '(exit 7)' \
    | PROBE_LOG="$1/bash.log" bash --rcfile "$1/bash-rc" -i >/dev/null 2>&1
  cat "$1/bash.log"
}

epoch() {
  need bash
  need zsh
  # shellcheck disable=SC2016 # the code belongs to bash
  bash -c 'if [ -n "${EPOCHREALTIME+x}" ]; then s=set; else s=unset; fi; printf "bash %s %s\n" "${BASH_VERSINFO[0]}" "${s}"'
  # shellcheck disable=SC2016 # the code belongs to zsh
  zsh -fc 'a=${EPOCHREALTIME+set}; zmodload zsh/datetime; b=${EPOCHREALTIME+set}; print -r -- "zsh before=${a:-unset} after=${b:-unset}"'
}

duration() {
  need bash
  need zsh
  # The bash plugin strips every non-digit (the decimal mark depends on the locale), subtracts, then appends 000.
  # shellcheck disable=SC2016 # the code belongs to bash
  bash -c '
    for pair in "1795924605.057327 1795924605.157400" "1795924605,057327 1795924605,157400"; do
      set -- ${pair}
      d=$((${2//[!0-9]} - ${1//[!0-9]}))
      printf "bash %s\n" "${d}000"
    done'
  # The zsh plugin multiplies a floating point difference and rounds with printf.
  # shellcheck disable=SC2016 # the code belongs to zsh
  zsh -fc 'zmodload zsh/datetime; a=1795924605.057327; b=1795924605.157400; printf -v d %.0f $(((b - a) * 1000000000)); print -r -- "zsh ${d}"'
}

case ${1-} in
  zsh-hooks)
    [ "$#" -eq 2 ] || fail 'usage: zsh-hooks DIR'
    zsh_hooks "$2"
    ;;
  bash-debug)
    [ "$#" -eq 2 ] || fail 'usage: bash-debug DIR'
    bash_debug "$2"
    ;;
  epoch) epoch ;;
  duration) duration ;;
  *) fail 'usage: hooks-probe.sh zsh-hooks|bash-debug|epoch|duration' ;;
esac
