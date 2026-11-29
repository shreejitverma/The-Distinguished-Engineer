#!/bin/sh
# zsh_posix_divergence.sh: Probe architectural divergences between native Zsh and POSIX sh.
# Probes word splitting, glob substitution, nomatch, multios, lastpipe,
# special builtin assignment scope, functionargzero, and arithmetic octal evaluation.

set -e

mode="${1:-all}"
tmpdir="${2:-}"

if [ -z "$tmpdir" ]; then
  tmpdir=$(mktemp -d 2>/dev/null || mktemp -d -t 'zsh_posix_lab')
  trap 'rm -rf "$tmpdir"' EXIT INT TERM
fi

probe_wordsplit() {
  v="alpha beta gamma"
  # shellcheck disable=SC2086,SC2248 # intentional unquoted expansion to test field splitting
  set -- $v
  printf 'wordsplit: count=%d args=<%s>\n' "$#" "$*"
}

probe_globsubst() {
  mkdir -p "$tmpdir/globtest"
  touch "$tmpdir/globtest/file1" "$tmpdir/globtest/file2"
  pattern="$tmpdir/globtest/file*"
  # shellcheck disable=SC2086,SC2248 # intentional unquoted expansion to test pathname expansion
  set -- $pattern
  printf 'globsubst: count=%d\n' "$#"
  rm -rf "$tmpdir/globtest"
}

probe_nomatch() {
  # Evaluated in a subshell because native zsh aborts the command on nomatch
  probe_rc=0
  # shellcheck disable=SC2034 # discarded output from eval probe
  res=$(eval 'set -- "$tmpdir"/nonexistent_glob_target_*' 2>/dev/null) || probe_rc=$?
  if [ "$probe_rc" -ne 0 ]; then
    printf 'nomatch: error (status=%d)\n' "$probe_rc"
  else
    printf 'nomatch: literal\n'
  fi
}

probe_multios() {
  f1="$tmpdir/multi1.out"
  f2="$tmpdir/multi2.out"
  rm -f "$f1" "$f2"
  # In native zsh MULTIOS duplicates stdout; in POSIX sh the second redirection replaces the first
  eval 'printf "%s\n" "payload" > "$f1" > "$f2"'
  s1=$(wc -c <"$f1" | tr -d ' ')
  s2=$(wc -c <"$f2" | tr -d ' ')
  printf 'multios: file1_bytes=%s file2_bytes=%s\n' "$s1" "$s2"
  rm -f "$f1" "$f2"
}

probe_lastpipe() {
  line=""
  # shellcheck disable=SC2030,SC2031 # intentional test of lastpipe subshell execution
  printf '%s\n' "stream_data" | read -r line
  # shellcheck disable=SC2031 # intentional test of lastpipe subshell execution
  if [ -n "$line" ]; then
    printf 'lastpipe: current_shell (%s)\n' "$line"
  else
    printf 'lastpipe: subshell (empty)\n'
  fi
}

probe_special() {
  ASSIGN_TEST=""
  ASSIGN_TEST="retained" :
  if [ "$ASSIGN_TEST" = "retained" ]; then
    printf 'special_builtin: persistent\n'
  else
    printf 'special_builtin: transient\n'
  fi
}

probe_funczero() {
  inner_func() {
    printf '%s\n' "$0"
  }
  zval=$(inner_func)
  case $zval in
    inner_func) printf 'funczero: function_name (%s)\n' "$zval" ;;
    *) printf 'funczero: script_name (%s)\n' "${zval##*/}" ;;
  esac
}

probe_arithoctal() {
  m="010"
  val=$((m + 1))
  printf 'arith_octal: 010+1=%d\n' "$val"
}

case $mode in
  wordsplit) probe_wordsplit ;;
  globsubst) probe_globsubst ;;
  nomatch) probe_nomatch ;;
  multios) probe_multios ;;
  lastpipe) probe_lastpipe ;;
  special) probe_special ;;
  funczero) probe_funczero ;;
  arithoctal) probe_arithoctal ;;
  all)
    probe_wordsplit
    probe_globsubst
    probe_nomatch
    probe_multios
    probe_lastpipe
    probe_special
    probe_funczero
    probe_arithoctal
    ;;
  *)
    printf 'unknown mode: %s\n' "$mode" >&2
    exit 1
    ;;
esac
