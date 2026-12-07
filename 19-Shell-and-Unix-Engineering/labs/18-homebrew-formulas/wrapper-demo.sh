#!/bin/sh
# wrapper-demo.sh: generate a Homebrew-style wrapper with wrapper.sh, run it, and report what happened.
#
# Usage: wrapper-demo.sh MODE WORKDIR
#   args          exec wrapper: arguments reach the target intact
#   status        exec wrapper: the target's exit status is the wrapper's
#   env           env wrapper: the baked-in variable reaches the target and beats an inherited one
#   inject-raw    env wrapper with a value holding command substitution: the value runs on every launch
#   inject-quoted the same value through env-quoted: it stays literal
#   quote-break   a double quote inside a value: the raw wrapper is a syntax error, the quoted one works
# WORKDIR must exist; the script writes only inside it and never removes anything.
set -u

mode=${1-}
work=${2-}
{ [ -n "$mode" ] && [ -d "$work" ]; } || {
  echo "usage: wrapper-demo.sh MODE WORKDIR" >&2
  exit 2
}
here=$(cd "$(dirname "$0")" && pwd)
bash_bin=$(command -v bash) || {
  echo "wrapper-demo.sh: no bash on PATH" >&2
  exit 2
}
LAB_BASH=$bash_bin
export LAB_BASH

# The target prints its arguments, the value of FOO, and leaves a marker so "it ran" is observable.
cat >"$work/target" <<'TARGET'
#!/bin/sh
: >"${0%/*}/ran"
printf '%d args:' "$#"
for a in "$@"; do printf ' <%s>' "$a"; done
printf '\n'
printf 'FOO=<%s>\n' "${FOO-unset}"
exit "${TARGET_STATUS:-0}"
TARGET
chmod +x "$work/target"
rm -f "$work/ran"

# gen KIND [KEY=VALUE...]: write $work/wrapper from wrapper.sh and make it executable.
gen() {
  kind=$1
  shift
  "$here/wrapper.sh" "$kind" "$work/target" ${1+"$@"} >"$work/wrapper" || exit 2
  chmod +x "$work/wrapper"
}

# ran: report whether the target left its marker.
ran() {
  if [ -e "$work/ran" ]; then echo "target ran"; else echo "target did not run"; fi
}

case $mode in
  args)
    gen exec
    "$work/wrapper" a 'b c' ''
    ;;
  status)
    gen exec
    TARGET_STATUS=7 "$work/wrapper" >/dev/null
    echo "status=$?"
    ;;
  env)
    gen env 'FOO=a b'
    FOO=outer "$work/wrapper" x
    ;;
  inject-raw)
    # shellcheck disable=SC2016 # the value must reach the wrapper as literal text
    gen env 'FOO=$(printf INJECTED)'
    "$work/wrapper"
    ;;
  inject-quoted)
    # shellcheck disable=SC2016 # the value must reach the wrapper as literal text
    gen env-quoted 'FOO=$(printf INJECTED)'
    "$work/wrapper"
    ;;
  quote-break)
    gen env 'FOO=a"b'
    "$work/wrapper" 2>/dev/null
    rc=$?
    outcome=$(ran)
    if [ "$rc" -ne 0 ]; then echo "raw wrapper failed, $outcome"; else echo "raw wrapper succeeded, $outcome"; fi
    rm -f "$work/ran"
    gen env-quoted 'FOO=a"b'
    "$work/wrapper"
    echo "quoted wrapper status=$?"
    ;;
  *)
    echo "wrapper-demo.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
