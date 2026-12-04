# shellcheck shell=bash
# probe-rc.bash: the rcfile of the interactive bash that comp_pty types at.
# PROBE_CASE picks the scenario; PROBE_LOG receives one line per completion call and PROBE_OUT
# one line per command that ran, so a test reads files instead of parsing the screen.
# Every command that "runs" is a shell function that writes a marker the typed keys cannot
# contain, so the echo of what was typed is never mistaken for an execution.

PS1='LAB> '
PS2='LAB2> '
bind 'set bell-style none'
bind 'set show-all-if-ambiguous off'
bind 'set completion-query-items 100'
bind 'set page-completions off'
bind 'set colored-stats off'
bind 'set colored-completion-prefix off'
set +o histexpand

# _probe_log ARG1 ARG2 ARG3: log the three arguments of a completion function and the COMP_*
# variables the engine set (COMP_TYPE and COMP_KEY exist from bash 4.0).
_probe_log() {
  printf 'args=<%s><%s><%s> point=%s cword=%s type=%s key=%s line=<%s> words=<%s>\n' \
    "$1" "$2" "$3" "$COMP_POINT" "$COMP_CWORD" "${COMP_TYPE-unset}" "${COMP_KEY-unset}" \
    "$COMP_LINE" "${COMP_WORDS[*]}" >>"$PROBE_LOG"
}

# _ran ARG...: what a "command" prints when it runs, one <arg> per argument.
_ran() {
  local a
  {
    printf 'ran %d args:' "$#"
    for a in "$@"; do printf ' <%s>' "$a"; done
    printf '\n'
  } >>"$PROBE_OUT"
}

demo() { _ran "$@"; }
fcmd() { _ran "$@"; }
zcmd() { _ran "$@"; }
dcmd() { _ran "$@"; }
scmd() { _ran "$@"; }
lazy() { _ran "$@"; }
ccmd() { _ran "$@"; }
hcmd() { _ran "$@"; }

# shellcheck source=SCRIPTDIR/demo-completion.bash
. "$PROBE_DIR/demo-completion.bash"

_p_demo() {
  _probe_log "$@"
  _demo "$@"
}
_p_quote() {
  _probe_log "$@"
  COMPREPLY=('my file')
}
_p_sort() {
  _probe_log "$@"
  COMPREPLY=(zebra apple mango)
}
_p_unfiltered() {
  _probe_log "$@"
  COMPREPLY=(zzz)
}
_p_none() {
  _probe_log "$@"
  COMPREPLY=()
}
_p_words() {
  _probe_log "$@"
  COMPREPLY=()
}
_p_leak() {
  _probe_log "$@"
  IFS=$'\n'
  COMPREPLY=()
}
_p_retry() {
  _probe_log "$@"
  complete -D -F _p_retry
  return 124
}
_p_loader() {
  _probe_log "$@"
  complete -W 'xalpha xbeta' "$1"
  return "${PROBE_LOADER_STATUS:-0}"
}

alias dalias=demo

case $PROBE_CASE in
  demo) complete -F _p_demo demo ;;
  missing-function) complete -F _p_does_not_exist fcmd ;;
  leak) complete -F _p_leak fcmd ;;
  alias-off) complete -F _p_demo demo ;;
  alias-on)
    shopt -s progcomp_alias
    complete -F _p_demo demo
    ;;
  progcomp-off)
    complete -F _p_demo demo
    shopt -u progcomp
    ;;
  quote-none) complete -F _p_quote fcmd ;;
  quote-filenames) complete -o filenames -F _p_quote fcmd ;;
  quote-noquote) complete -o filenames -o noquote -F _p_quote fcmd ;;
  nosort-off) complete -F _p_sort scmd ;;
  nosort-on) complete -o nosort -F _p_sort scmd ;;
  unfiltered) complete -F _p_unfiltered zcmd ;;
  default-off) complete -F _p_none dcmd ;;
  default-on) complete -o default -F _p_none dcmd ;;
  loader) complete -D -F _p_loader ;;
  retry-loop) complete -D -F _p_retry ;;
  cmd) complete -C "$PROBE_DIR/comp_cmd.sh" ccmd ;;
  colon-default) complete -F _p_words hcmd ;;
  colon-removed)
    COMP_WORDBREAKS=${COMP_WORDBREAKS//:/}
    complete -F _p_words hcmd
    ;;
  empty-initial)
    complete -E -F _p_words
    complete -I -F _p_words
    ;;
  types)
    complete -F _p_demo demo
    bind '"\C-xm": menu-complete'
    ;;
  types-insert) complete -F _p_demo demo ;;
  types-show-all)
    bind 'set show-all-if-ambiguous on'
    complete -F _p_demo demo
    ;;
  *) echo "probe-rc: unknown case $PROBE_CASE" >&2 ;;
esac
