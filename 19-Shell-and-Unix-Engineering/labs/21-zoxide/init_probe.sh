#!/bin/sh
# init_probe.sh SCENARIO INIT_ARG...
#
# Evaluates `zoxide init INIT_ARG...` in the shell running this script, then runs one SCENARIO
# against the directory tree under $LAB_ROOT and prints what the shell actually did.
# The caller sets LAB_ROOT, HOME and _ZO_DATA_DIR (all under the test's temporary directory).
# For example: init_probe.sh keyword posix --hook prompt
#
# Scenarios:
#   direct    z with one existing directory: prints the status and where the shell ended up
#   keyword   z KEYWORD cds to the highest-ranked match
#   rotate    z KEYWORD twice from the top match lands on the second match (--exclude of $PWD)
#   hook      the hook function adds the current directory to the database (bash: history on)
#   hook_nohistory  the same call with bash history off, as in every script
#   autoadd   a plain cd, with no hook call, may already list the directory (zsh chpwd runs in scripts)
#   noargs    z with no arguments goes to $HOME (prints at_home=yes)
#   dash      z - returns to $OLDPWD
#   status    the hook function run after a command that failed with 7: what $? holds afterwards
#   echo      with _ZO_ECHO=1, z prints the directory it entered
#   nomatch   z with an unmatched keyword fails and leaves $PWD alone
#   names     a directory name with a space, glob and quote characters survives a jump
#   defined   which of z, zi, j, ji, __zoxide_z exist after init
#   twice     evaluating the init text twice registers the hook once
# No set -u: the zoxide templates expand "$@" with no arguments (z with no arguments), which posh
# 0.14.1 rejects under nounset ("@: parameter not set") although POSIX exempts @ and *.

scenario=$1
shift
root=${LAB_ROOT:?LAB_ROOT must name the lab tree}

# The init text is data produced by the zoxide binary; evaluating it is how it is meant to be used.
text=$(zoxide init "$@") || exit 1
eval "$text"

mkdir -p "$root/work/proj-x" "$root/home/proj-y" "$root/alpha"
cd "$root" || exit 1

# listed: say whether $root/alpha is in the database, computed from the database itself.
listed() {
  list=$(zoxide query -l -a) || return 1
  if grep -qxF "$root/alpha" <<EOF
$list
EOF
  then
    echo yes
  else
    echo no
  fi
}

case $scenario in
  direct)
    rc=0
    z "$root/alpha" || rc=$?
    echo "rc=$rc pwd=${PWD#"$root"}"
    ;;
  keyword)
    zoxide add "$root/work/proj-x"
    zoxide add "$root/home/proj-y"
    zoxide add "$root/home/proj-y"
    z proj || exit 1
    echo "pwd=${PWD#"$root"}"
    ;;
  rotate)
    zoxide add "$root/work/proj-x"
    zoxide add "$root/home/proj-y"
    zoxide add "$root/home/proj-y"
    z proj || exit 1
    first=${PWD#"$root"}
    z proj || exit 1
    echo "first=$first second=${PWD#"$root"}"
    ;;
  hook)
    # bash only records directories while its history is on, which a script leaves off
    case ${BASH_VERSION-} in
      ?*) eval 'set -o history' ;; # eval: only bash has this option, and sh syntax checkers reject it
      *) ;;
    esac
    cd "$root/alpha" || exit 1
    __zoxide_hook
    state=$(listed)
    echo "alpha_listed=$state"
    ;;
  hook_nohistory)
    cd "$root/alpha" || exit 1
    __zoxide_hook
    state=$(listed)
    echo "alpha_listed=$state"
    ;;
  autoadd)
    cd "$root/alpha" || exit 1
    state=$(listed)
    echo "alpha_listed=$state"
    ;;
  noargs)
    z || exit 1
    if [ "$PWD" = "$HOME" ]; then echo at_home=yes; else echo "at_home=no pwd=$PWD"; fi
    ;;
  dash)
    cd "$root/alpha" || exit 1
    cd "$root/work" || exit 1
    z - || exit 1
    echo "pwd=${PWD#"$root"}"
    ;;
  status)
    (exit 7)
    __zoxide_hook
    echo "after=$?"
    ;;
  echo)
    z "$root/alpha"
    ;;
  nomatch)
    rc=0
    z no-such-keyword-xyz 2>/dev/null || rc=$?
    echo "rc=$rc pwd=${PWD#"$root"}"
    ;;
  names)
    odd="$root/odd dir *[x] \$HOME 'q'"
    mkdir -p "$odd"
    zoxide add "$odd"
    cd "$root" || exit 1
    z odd || exit 1
    echo "pwd=${PWD#"$root"}"
    ;;
  defined)
    for name in z zi j ji __zoxide_z; do
      if command -v "$name" >/dev/null 2>&1; then
        printf '%s=yes ' "$name"
      else
        printf '%s=no ' "$name"
      fi
    done
    echo
    ;;
  twice)
    text=$(zoxide init "$@") || exit 1
    eval "$text"
    # Count the occurrences of the hook name in every place a template may register it.
    rest=${PS1-}${PROMPT_COMMAND-}
    if [ -n "${ZSH_VERSION-}" ]; then
      eval 'rest=$rest${precmd_functions[*]-}${chpwd_functions[*]-}'
    fi
    n=0
    while :; do
      case $rest in
        *__zoxide_hook*)
          n=$((n + 1))
          rest=${rest#*__zoxide_hook}
          ;;
        *) break ;;
      esac
    done
    echo "hook_registrations=$n"
    ;;
  *)
    echo "unknown scenario: $scenario" >&2
    exit 2
    ;;
esac
