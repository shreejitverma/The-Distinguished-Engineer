#!/bin/sh
# modules-parse: read /proc/modules-format text and answer questions about it.
# Columns: name size refcount users state address [(taint flags)]; users is "-" or "a,b," with a
# trailing comma, and may contain "[permanent],".
# Usage: modules-parse.sh list FILE | users FILE NAME | unload-order FILE NAME | norm NAME
# Module names compare with "-" and "_" equal, as modprobe(8) does.
# shellcheck disable=SC2312 # norm is a pure tr pipe; its failure would surface as a name mismatch
cmd=${1-}
norm() { printf '%s\n' "$1" | tr - _; }

# users_of FILE NAME: print the modules that use NAME, one per line; status 1 if NAME is not loaded.
users_of() {
  want=$(norm "$2")
  found=1
  while read -r name _size _refs users _rest; do
    if [ "$(norm "$name")" = "$want" ]; then
      found=0
      [ "$users" = - ] && users=
      printf '%s\n' "$users" | tr ',' '\n' | grep -v '^$' || true
    fi
  done <"$1"
  return "$found"
}

# visit NAME DEPTH: print the transitive users of NAME deepest first, then NAME.
visit() {
  users_of "$file" "$1" >"$tmp/$2" || return 1
  while read -r u; do
    [ "$u" = '[permanent]' ] && continue
    case " $seen " in
      *" $u "*) continue ;;
      *) ;;
    esac
    visit "$u" "$(($2 + 1))" || return 1
  done <"$tmp/$2"
  case " $seen " in
    *" $1 "*) return 0 ;;
    *) ;;
  esac
  seen="$seen $1"
  printf '%s\n' "$1"
}

case $cmd in
  norm)
    norm "$2"
    ;;
  list)
    while read -r name size refs _users state _addr taint; do
      printf '%s size=%s refs=%s state=%s taint=%s\n' "$name" "$size" "$refs" "$state" "${taint:-none}"
    done <"$2"
    ;;
  users)
    users_of "$2" "$3" || {
      echo "not loaded: $3" >&2
      exit 1
    }
    ;;
  unload-order)
    file=$2
    seen=
    tmp=$(mktemp -d) || exit 1
    trap 'rm -rf "$tmp"' EXIT
    visit "$(norm "$3")" 0 || {
      echo "not loaded: $3" >&2
      exit 1
    }
    ;;
  *)
    echo "usage: modules-parse.sh list|users|unload-order|norm ..." >&2
    exit 2
    ;;
esac
