#!/bin/sh
# safe-rm.sh PATH...: remove PATH... only when every operand resolves inside SAFE_RM_ROOT.
# Environment:
#   SAFE_RM_ROOT  required; an absolute path to a directory at least two levels deep
#   SAFE_RM_MAX   maximum number of operands (default 20)
#   RM_CMD        the delete command (default rm; the lab substitutes a test double)
# Refusals exit 64 and delete nothing: the check runs over all operands before the first deletion.
die() {
  printf 'safe-rm: %s\n' "$*" >&2
  exit 64
}

root_in=${SAFE_RM_ROOT:-}
[ -n "$root_in" ] || die "SAFE_RM_ROOT is not set"
case $root_in in
  /*) ;;
  *) die "SAFE_RM_ROOT must be absolute: $root_in" ;;
esac
root=$(cd -P -- "$root_in" 2>/dev/null && pwd -P) || die "SAFE_RM_ROOT is not a directory: $root_in"
case ${root#/} in
  */*) ;;
  *) die "SAFE_RM_ROOT is too shallow: $root" ;;
esac

max=${SAFE_RM_MAX:-20}
[ "$#" -gt 0 ] || die "no operands"
[ "$#" -le "$max" ] || die "$# operands exceeds SAFE_RM_MAX=$max"

for p in "$@"; do
  [ -n "$p" ] || die "empty operand"
  case $p in
    /*) ;;
    *) die "operand must be absolute: $p" ;;
  esac
  case $p in
    */) die "operand ends with a slash: $p" ;;
    *) ;;
  esac
  case /$p/ in
    */../* | */./*) die "operand has a . or .. component: $p" ;;
    *) ;;
  esac
  parent=${p%/*}
  [ -n "$parent" ] || parent=/
  phys=$(cd -P -- "$parent" 2>/dev/null && pwd -P) || die "cannot resolve the parent of: $p"
  case $phys/ in
    "$root"/*) ;;
    *) die "outside SAFE_RM_ROOT: $p" ;;
  esac
done

exec "${RM_CMD:-rm}" -rf -- "$@"
