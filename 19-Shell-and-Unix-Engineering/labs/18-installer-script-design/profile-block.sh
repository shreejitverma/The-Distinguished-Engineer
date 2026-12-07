#!/bin/sh
# Add or remove one marked block in a shell startup file, writing in place.
#   profile-block.sh add FILE ID LINE
#   profile-block.sh remove FILE ID
# ID is [A-Za-z0-9_-]+. The block is the line "# >>> ID >>>", LINE, and "# <<< ID <<<".
# In place (cat > FILE, never mv over FILE) keeps a dotfile symlink, owner, and mode.
# Exit codes: 0 done or nothing to do, 1 refused (unterminated block), 2 usage error.

set -u

fail() {
  printf 'profile-block: %s\n' "$1" >&2
  exit "${2:-1}"
}

usage() {
  fail 'usage: profile-block.sh add FILE ID LINE | remove FILE ID' 2
}

check_id() {
  case $1 in
    *[!A-Za-z0-9_-]* | '') fail "bad ID: $1" 2 ;;
    *) ;;
  esac
}

has_line() {
  grep -qxF "$2" "$1" 2>/dev/null
}

do_add() {
  file=$1
  begin="# >>> $2 >>>"
  end="# <<< $2 <<<"
  if [ -e "$file" ] && has_line "$file" "$begin"; then
    printf 'already present\n'
    return 0
  fi
  [ -e "$file" ] || : >"$file" || fail "cannot create $file"
  # A last line without a newline would otherwise swallow our begin marker.
  if [ -s "$file" ]; then
    last=$(tail -c 1 "$file")
    [ -z "$last" ] || printf '\n' >>"$file" || fail "cannot append to $file"
  fi
  printf '%s\n%s\n%s\n' "$begin" "$3" "$end" >>"$file" || fail "cannot append to $file"
  printf 'added\n'
}

do_remove() {
  file=$1
  begin="# >>> $2 >>>"
  end="# <<< $2 <<<"
  if [ ! -e "$file" ] || ! has_line "$file" "$begin"; then
    printf 'not present\n'
    return 0
  fi
  tmp=$(mktemp "${TMPDIR:-/tmp}/profile-block.XXXXXX") || fail 'cannot create scratch file'
  # An unterminated block keeps every line (awk exits 3) so a hand-edited file loses nothing.
  awk -v b="$begin" -v e="$end" '
    inb { buf = buf $0 "\n"; if ($0 == e) { inb = 0; buf = "" } ; next }
    $0 == b { inb = 1; buf = $0 "\n"; next }
    { print }
    END { if (inb) exit 3 }
  ' "$file" >"$tmp"
  awk_status=$? # not "status": native zsh keeps that name as a read-only alias of $?
  if [ "$awk_status" -ne 0 ]; then
    rm -f "$tmp"
    fail "block $2 has no end marker in $file; edit it by hand" 1
  fi
  cat "$tmp" >"$file" || fail "cannot rewrite $file"
  rm -f "$tmp"
  printf 'removed\n'
}

main() {
  [ "$#" -ge 1 ] || usage
  action=$1
  shift
  case $action in
    add)
      [ "$#" -eq 3 ] || usage
      check_id "$2"
      do_add "$@"
      ;;
    remove)
      [ "$#" -eq 2 ] || usage
      check_id "$2"
      do_remove "$@"
      ;;
    *) usage ;;
  esac
}

main ${1+"$@"}
