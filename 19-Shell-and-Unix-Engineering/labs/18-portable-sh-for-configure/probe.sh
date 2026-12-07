#!/bin/sh
# Probes for the portable-sh-for-configure note.
# Usage: probe.sh MODE [ARG...]
# Every mode starts after the sanitizing prologue, as a configure script does.
# shellcheck disable=SC2268,SC3037,SC2028,SC3062 # the probes test non-portable constructs and the X-prefix idiom on purpose
case $0 in
  */*) lab_dir=${0%/*} ;;
  *) lab_dir=. ;;
esac
# shellcheck source=SCRIPTDIR/prologue.sh
. "$lab_dir/prologue.sh"

mode=${1-}
if test $# -gt 0; then
  shift
fi

case $mode in
  state)
    # What the prologue left behind, computed from the live shell.
    case $IFS in
      " $as_tab$as_nl") ifs=default ;;
      *) ifs=changed ;;
    esac
    posix=n/a
    if test ${BASH_VERSION+y}; then
      if [ -o posix ]; then posix=on; else posix=off; fi
    fi
    printf 'ifs=%s\n' "$ifs"
    printf 'lc_all=%s language=%s dualcase=%s\n' "$LC_ALL" "$LANGUAGE" "$DUALCASE"
    printf 'cdpath=%s mail=%s mailpath=%s grep_options=%s clicolor_force=%s\n' \
      "${CDPATH-unset}" "${MAIL-unset}" "${MAILPATH-unset}" "${GREP_OPTIONS-unset}" "${CLICOLOR_FORCE-unset}"
    printf 'nullcmd=%s posix=%s\n' "${NULLCMD-unset}" "$posix"
    ;;
  split)
    x='a  b'
    # shellcheck disable=SC2086 # the unquoted expansion is the behavior under test
    set -- $x
    printf 'fields=%s\n' "$#"
    ;;
  args)
    plain=$(lab_count "$@")
    guarded=$(lab_count ${1+"$@"})
    printf 'plain=%s\n' "$plain"
    printf 'guarded=%s\n' "$guarded"
    ;;
  args-nounset)
    set -u
    plain=$(lab_count "$@")
    guarded=$(lab_count ${1+"$@"})
    printf 'plain=%s\n' "$plain"
    printf 'guarded=%s\n' "$guarded"
    ;;
  path-walk)
    lab_path_walk "$1"
    ;;
  append)
    v=
    lab_fn_append v a
    lab_fn_append v 'b c'
    lab_fn_append v '*'
    printf 'value=<%s>\n' "$v"
    ;;
  append-mech)
    printf '%s\n' "$lab_append_mech"
    ;;
  arith)
    lab_fn_arith "$@"
    printf 'mech=%s val=%s\n' "$lab_arith_mech" "$lab_val"
    ;;
  exit-trap)
    # shellcheck disable=SC2016 # expanded when the trap runs
    trap 'printf "trap-sees=%s\n" "$?"' 0
    (exit 42)
    lab_fn_exit 42
    ;;
  test-idiom)
    # The X prefix keeps operator-looking strings from being parsed as operators.
    for s in '!' '-n' '-z' '(' ')' '=' '-a' '-o' '-e' 'x' ''; do
      same=n
      diff=n
      empty=n
      if test "X$s" = "X$s"; then same=y; fi
      if test "X$s" != "Xx"; then diff=y; fi
      if test "X$s" = X; then empty=y; fi
      printf 's=<%s> same=%s differs-from-x=%s empty=%s\n' "$s" "$same" "$diff" "$empty"
    done
    ;;
  echo-class)
    # Classify what the shell's own echo does; the sentinel keeps trailing newlines.
    a=$(
      echo '\n'
      printf x
    )
    a=${a%x}
    nl='
'
    case $a in
      '\n'"$nl") escape=literal ;;
      "$nl$nl") escape=interpreted ;;
      *) escape=other ;;
    esac
    b=$(
      echo -n x
      printf y
    )
    b=${b%y}
    case $b in
      x) option=honored ;;
      "-n x$nl") option=printed ;;
      *) option=other ;;
    esac
    printf 'echo-backslash-n=%s echo-n=%s\n' "$escape" "$option"
    ;;
  printf-exact)
    # lab_echo must reproduce every one of these exactly.
    for s in '-n' '-e' '-' '--' '\n' '\c' 'a\\b' '%s' '-n -e'; do
      got=$(
        lab_echo "$s"
        printf x
      )
      got=${got%x}
      nl='
'
      if test "X$got" = "X$s$nl"; then ok=yes; else ok=no; fi
      printf 's=<%s> exact=%s\n' "$s" "$ok"
    done
    ;;
  dot-path)
    # Source a file by bare name from the current directory with an empty search path.
    cd "$1" || exit 1
    printf 'lab_dotted=yes\n' >lab-dotted.sh
    # The search path is empty only around the dot: mksh has no printf builtin, and yash runs a
    # regular builtin such as printf only when PATH finds the utility, so printf needs the real PATH.
    saved_path=$PATH
    # shellcheck disable=SC2123 # the empty search path is the experiment
    PATH=/nonexistent
    # shellcheck disable=SC1091,SC2154 # the file is created at run time
    . lab-dotted.sh
    PATH=$saved_path
    # shellcheck disable=SC2154 # set by the sourced file
    printf 'sourced=%s\n' "$lab_dotted"
    ;;
  dot-anchored)
    cd "$1" || exit 1
    printf 'lab_dotted=yes\n' >lab-dotted.sh
    # The search path is empty only around the dot: mksh has no printf builtin, and yash runs a
    # regular builtin such as printf only when PATH finds the utility, so printf needs the real PATH.
    saved_path=$PATH
    # shellcheck disable=SC2123 # the empty search path is the experiment
    PATH=/nonexistent
    # shellcheck disable=SC1091,SC2154 # the file is created at run time
    . ./lab-dotted.sh
    PATH=$saved_path
    # shellcheck disable=SC2154 # set by the sourced file
    printf 'sourced=%s\n' "$lab_dotted"
    ;;
  *)
    printf '%s: unknown mode: %s\n' "$0" "$mode" >&2
    exit 2
    ;;
esac
