# shellcheck shell=bash
# emulate -L in a sourced file is restored only if the source ran inside a function.
emulate -R zsh
lib=$3/lib.sh
echo 'emulate -L sh' >"$lib"
inside() {
  local m
  # shellcheck source=/dev/null # the file is written just above
  . "$lib"
  m=$(emulate)
  echo "inside the function: mode=$m"
}
inside
m=$(emulate)
echo "after the function: mode=$m"
# shellcheck source=/dev/null # the file is written just above
. "$lib"
m=$(emulate)
echo "after a top-level source: mode=$m"
