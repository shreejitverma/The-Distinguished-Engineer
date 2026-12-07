#!/bin/sh
# ash-probe.sh MODE: print one measured fact about the shell that runs this script.
# Every value printed is computed by the shell under test, never a constant.
#   squote       the value of $'A\x41\102' (decoded "AAB", or a literal "$" in front of a quoted word)
#   squote-esc   the length of $'\e' (1 when decoded, 2 when the backslash is kept, 3 when $ is literal)
#   squote-nul   the length of a$'b\0c'd (4 when \0 is dropped and the next character kept, 3 when it discards through it)
#   echo-len     the length of the output of: echo 'a\tb' (3 = escape decoded, 4 = left alone)
#   dbracket-q   the status of [[ abc == "$p" ]] with p='a*' (0 = quoted pattern still globs)
#   dbracket-n   the status of [[ -n $unset ]] (0 = the empty expansion vanished, 1 = tested empty)
#   pipe-read    what "echo x | read v" leaves in v (x, or "unset" when the stage ran in a subshell)
mode=${1-}
case $mode in
  squote)
    # shellcheck disable=SC3003 # $'...' is the construct under test
    v=$'A\x41\102'
    printf '%s\n' "$v"
    ;;
  squote-esc)
    # shellcheck disable=SC3003 # $'...' is the construct under test
    v=$'\e'
    printf '%s\n' "${#v}"
    ;;
  squote-nul)
    # shellcheck disable=SC3003 # $'...' is the construct under test
    v=a$'b\0c'd
    printf '%s\n' "${#v}"
    ;;
  echo-len)
    # shellcheck disable=SC2116,SC2028 # echo with a backslash operand is the construct under test
    v=$(echo 'a\tb')
    printf '%s\n' "${#v}"
    ;;
  dbracket-q)
    # shellcheck disable=SC2034 # p is read by the eval string below
    p='a*'
    (
      # shellcheck disable=SC2123 # exclude the standalone BusyBox double-bracket executable
      PATH=/dev/null
      # shellcheck disable=SC2016 # the expansion belongs to the shell under test
      eval '[[ abc == "$p" ]]'
    ) 2>/dev/null
    printf '%s\n' "$?"
    ;;
  dbracket-n)
    unset u
    (
      # shellcheck disable=SC2123 # exclude the standalone BusyBox double-bracket executable
      PATH=/dev/null
      # shellcheck disable=SC2016 # the expansion belongs to the shell under test
      eval '[[ -n $u ]]'
    ) 2>/dev/null
    printf '%s\n' "$?"
    ;;
  pipe-read)
    unset v
    # shellcheck disable=SC2030,SC2031 # the lost assignment is the behavior under test
    echo x | read -r v
    # shellcheck disable=SC2031 # reading the unchanged parent value is the point
    printf '%s\n' "${v-unset}"
    ;;
  *)
    printf 'usage: ash-probe.sh squote|squote-esc|squote-nul|echo-len|dbracket-q|dbracket-n|pipe-read\n' >&2
    exit 2
    ;;
esac
