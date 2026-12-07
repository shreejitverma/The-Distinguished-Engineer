#!/bin/sh
# Probe for zsh emulation modes; every line it prints is computed by the shell under test.
#
#   has-emulate        yes or no: is the emulate builtin present
#   mode               the emulation the shell is in now, or none
#   in EMU CODE        run CODE under "emulate EMU -c" (EMU=current: plain eval, no change)
#   status             exit status and mode after "emulate sh -c false"
#   names              the mode that "emulate NAME" selects for each NAME
#   argv0              the mode a zsh binary starts in under each argv[0]
#   startup            start-up emulation versus the in-shell emulate builtin
#   lists              how many options "emulate -l sh" and "emulate -lR sh" list
#   frag NAME [DIR]    source the zsh-only fragment NAME.zsh next to this script
#
# Every mode except has-emulate and mode prints "no emulate" and exits 3 when the
# shell has no emulate builtin (every shell but zsh), so a test can assert that.
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 2

need_emulate() {
  if ! command -v emulate >/dev/null 2>&1; then
    echo "no emulate"
    exit 3
  fi
}

# zsh_binary: the zsh executable to start children with; LAB_ZSH overrides the name "zsh".
zsh_binary() {
  zsh_bin=$(command -v "${LAB_ZSH:-zsh}") || {
    echo "no zsh binary"
    exit 4
  }
}

case ${1-} in
  has-emulate)
    if command -v emulate >/dev/null 2>&1; then echo yes; else echo no; fi
    ;;
  mode)
    if command -v emulate >/dev/null 2>&1; then emulate; else echo none; fi
    ;;
  in)
    need_emulate
    if [ "$2" = current ]; then
      eval "$3"
    else
      emulate "$2" -c "$3"
    fi
    ;;
  status)
    need_emulate
    emulate sh -c false
    s=$?
    m=$(emulate)
    echo "$s $m"
    ;;
  names)
    need_emulate
    for n in sh bash dash ksh ksh93 csh zsh rsh xyz; do
      (
        emulate "$n"
        m=$(emulate)
        echo "$n:$m"
      )
    done
    ;;
  argv0)
    need_emulate
    zsh_binary
    for n in sh ksh bash zsh dash csh fish xyz; do
      # shellcheck disable=SC3038 # exec -a is zsh syntax and this mode runs only when emulate exists
      out=$(ZDOTDIR=$here exec -a "$n" "$zsh_bin" -f -c emulate) || exit "$?"
      printf '%s:%s\n' "$n" "$out"
    done
    ;;
  startup)
    need_emulate
    zsh_binary
    # Each child prints: mode, length of IFS, whether assigning "path" changed PATH, field count.
    # shellcheck disable=SC2016 # the probe is code for the zsh child, not for this shell
    probe='p=$PATH; path=/lab-probe; case $PATH in /lab-probe*) s=special ;; *) s=plain ;; esac; PATH=$p
x="a b"; set -- $x; echo "$(emulate) ifs=${#IFS} path=$s split=$#"'
    printf 'native: '
    "$zsh_bin" -f -c "$probe"
    printf 'start-up sh: '
    "$zsh_bin" --emulate sh -c "$probe"
    printf 'start-up sh then +o shwordsplit: '
    "$zsh_bin" --emulate sh +o shwordsplit -c "$probe"
    printf 'in-shell sh: '
    "$zsh_bin" -f -c "emulate sh; $probe"
    ;;
  lists)
    need_emulate
    changed=$(emulate -l sh) || exit "$?"
    all=$(emulate -lR sh) || exit "$?"
    p=$(printf '%s' "$changed" | awk 'END { print NR + 0 }') || exit "$?"
    r=$(printf '%s' "$all" | awk 'END { print NR + 0 }') || exit "$?"
    echo "$p $r"
    ;;
  frag)
    need_emulate
    # shellcheck source=/dev/null # the fragment is zsh code chosen by the test
    . "$here/$2.zsh"
    ;;
  *)
    echo "usage: emu.sh has-emulate|mode|in|status|names|argv0|startup|lists|frag" >&2
    exit 2
    ;;
esac
