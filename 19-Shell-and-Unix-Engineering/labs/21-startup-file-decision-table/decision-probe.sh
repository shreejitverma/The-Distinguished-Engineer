#!/bin/sh
# decision-probe: start a shell in a sandbox HOME in which every startup file records that it ran,
# then report which files ran, what the command saw, and how the shell exited.
# Usage: decision-probe.sh MODE SHELL [SHELL_ARG...]
#   TMPDIR must name a scratch directory; the sandbox is a mktemp -d directory inside it.
#   SHELL_ARG... are passed to the shell before the options the mode adds, so a test can add
#   an off switch such as -f or --noprofile --norc.
# Output, three lines:
#   trace: TAG...    the startup files that ran, in order ("-" when none ran)
#   body: FACT       what the -c command printed: interactive=yes|no, computed from $- ("-" if nothing)
#   status: N        the shell's exit status
# The shell runs under env -i with PATH, HOME (the sandbox), ENV naming a tagged file, and BASH_ENV
# naming another. HOME holds every per-user startup file of bash, zsh, ksh93, mksh, and yash, each
# tagged with its name without the dot (.bash_profile -> bash_profile); ENV is tagged ENV.
# Modes (the shell options each adds after SHELL and SHELL_ARG..., then -c BODY):
#   plain      none
#   i          -i
#   l          -l
#   li         -l -i
#   argv0-i    -i, with argv[0] "-NAME" (how login(1) marks a login shell), through launch.c
#   noenv-i    -i, with ENV not set
#   zdotdir    li, with ZDOTDIR naming a second directory whose files carry the tag zd-NAME
#   nested     plain, but the body starts three more copies of the shell, each with -c ':'
#   sh-li      li, with the shell started under the name sh (a symlink in the sandbox)
# PROBE_BRIDGE=1 replaces ~/.bash_profile with the common bridge: tag, then source ~/.bashrc when
# the shell is interactive.

usage() {
  sed -n '3,4s/^# \{0,1\}//p' "$0" >&2
  exit 2
}

die() {
  printf 'decision-probe: %s\n' "$*" >&2
  exit 2
}

[ "$#" -ge 2 ] || usage
mode=$1
shift
case $mode in
  plain | i | l | li | argv0-i | noenv-i | zdotdir | nested | sh-li) ;;
  *) die "unknown mode '$mode'" ;;
esac
[ -n "${TMPDIR-}" ] || die "set TMPDIR to a scratch directory"

here=$(cd "$(dirname "$0")" && pwd -P) || die "cannot find the probe's directory"
shell=$(command -v "$1") || die "shell not found: $1"
shift
sandbox=$(mktemp -d "$TMPDIR/decision.XXXXXX") || die "mktemp failed"
home=$sandbox/home
zd=$sandbox/zd
trace=$sandbox/trace
mkdir "$home" "$zd" || die "mkdir failed"
: >"$trace"

# tag_file PATH TAG: write a startup file that appends TAG to the trace.
tag_file() {
  printf '%s\n' "printf '%s\\n' $2 >>'$trace'" >"$1"
}

for name in profile bash_profile bash_login bashrc zshenv zprofile zshrc zlogin \
  kshrc mkshrc yashrc yash_profile; do
  tag_file "$home/.$name" "$name"
done
for name in zshenv zprofile zshrc zlogin; do
  tag_file "$zd/.$name" "zd-$name"
done
tag_file "$sandbox/env.sh" ENV
tag_file "$sandbox/bash_env.sh" BASH_ENV

if [ "${PROBE_BRIDGE-}" = 1 ]; then
  {
    printf '%s\n' "printf '%s\\n' bash_profile >>'$trace'"
    # shellcheck disable=SC2016 # the expansions belong to the shell that runs the file
    printf '%s\n' 'case $- in *i*) . "$HOME/.bashrc" ;; esac'
  } >"$home/.bash_profile"
fi

# The command the shell runs. It computes what it reports from $-.
# shellcheck disable=SC2016 # the expansions belong to the shell under test
body='case $- in *i*) i=yes ;; *) i=no ;; esac
printf "%s\n" "lab-decision-body: interactive=$i"'

# Start with the shell and its fixed arguments, then add the mode's options.
set -- "$shell" "$@"
base=${shell##*/}
case $mode in
  sh-li)
    mkdir "$sandbox/bin" || die "mkdir failed"
    ln -s "$shell" "$sandbox/bin/sh" || die "ln failed"
    case $base in
      busybox) shift 2 ;; # the name sh alone selects ash
      *) shift ;;
    esac
    set -- "$sandbox/bin/sh" "$@"
    ;;
  *) ;;
esac
case $mode in
  i | argv0-i | noenv-i) set -- "$@" -i ;;
  l) set -- "$@" -l ;;
  li | zdotdir | sh-li) set -- "$@" -l -i ;;
  *) ;;
esac

if [ "$mode" = nested ]; then
  # Each of the three nested shells is the shell under test again, with the same words.
  quoted=
  for word in "$@"; do
    quoted="$quoted '$word'"
  done
  body="n=0
while [ \$n -lt 3 ]; do
  $quoted -c : || exit 1
  n=\$((n + 1))
done
$body"
fi
set -- "$@" -c "$body"

if [ "$mode" = argv0-i ]; then
  "${CC:-cc}" -o "$sandbox/launch" "$here/launch.c" || die "cannot compile launch.c"
  if [ "$base" = busybox ]; then
    base=$2 # "-ash" selects the applet and marks a login shell
    shift 2
    set -- "$shell" "$@"
  fi
  set -- "$sandbox/launch" -a "-$base" "$@"
fi

case $mode in
  zdotdir) set -- "ZDOTDIR=$zd" "$@" ;;
  *) ;;
esac
if [ "$mode" = noenv-i ]; then
  set -- env -i "PATH=$PATH" "HOME=$home" "BASH_ENV=$sandbox/bash_env.sh" "$@"
else
  set -- env -i "PATH=$PATH" "HOME=$home" "ENV=$sandbox/env.sh" "BASH_ENV=$sandbox/bash_env.sh" "$@"
fi

(cd "$home" && exec "$@") >"$sandbox/out" 2>"$sandbox/err" </dev/null
rc=$?

# join FILE: print the lines of FILE on one line, separated by spaces, or "-" when it is empty.
join() {
  joined=
  while IFS= read -r line; do
    joined="$joined${joined:+ }$line"
  done <"$1"
  printf '%s\n' "${joined:--}"
}

traced=$(join "$trace") || traced="?"
# Some interactive shells also print a startup banner on stdout.
printed=$(sed -n 's/^lab-decision-body: //p' "$sandbox/out") || printed="?"
printed=${printed:--}
printf 'trace: %s\n' "$traced"
printf 'body: %s\n' "$printed"
printf 'status: %s\n' "$rc"
if [ -n "${DECISION_PROBE_STDERR-}" ]; then
  sed 's/^/stderr: /' "$sandbox/err"
fi
rm -rf "$sandbox"
