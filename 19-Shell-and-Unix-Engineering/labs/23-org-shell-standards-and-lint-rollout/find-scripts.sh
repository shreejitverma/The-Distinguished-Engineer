#!/bin/sh
# find-scripts.sh MODE DIR: list the shell scripts under DIR, one path per line, sorted, as found by find(1).
#   all       every regular file whose first line is a shebang naming a shell (sh, bash, dash, ash, ksh, ksh93, mksh, zsh, busybox),
#             directly or through env, whatever its name; this is what a lint gate must cover.
#   glob      every regular file named *.sh; the naive coverage that a `shellcheck **/*.sh` rule gives.
#   unmarked  every *.sh file that has no shebang at all (ShellCheck reports SC2148 for these unless a shell directive is present).
# Symlinks are not followed and a file name may not contain a newline.
set -eu

# shebang_shell LINE: print the basename of the shell a shebang line names, or nothing when the line is not such a shebang.
# Words are separated by single spaces only; env options (-S, -i) and NAME=value words are skipped.
shebang_shell() {
  case $1 in
    '#!'*) ;;
    *) return 0 ;;
  esac
  text=${1#'#!'}
  seen_env=no
  while :; do
    while [ "${text# }" != "$text" ]; do text=${text# }; done
    [ -n "$text" ] || return 0
    word=${text%% *}
    text=${text#"$word"}
    if [ "$seen_env" = yes ]; then
      case $word in
        -* | *=*) continue ;;
        *) ;;
      esac
    fi
    base=${word##*/}
    case $base in
      env) seen_env=yes ;;
      sh | bash | dash | ash | ksh | ksh93 | mksh | zsh | busybox)
        printf '%s\n' "$base"
        return 0
        ;;
      *) return 0 ;;
    esac
  done
}

# first_line FILE: print the first line of FILE (empty for an empty file).
first_line() {
  line=
  IFS= read -r line <"$1" || [ -n "$line" ] || line=
  printf '%s\n' "$line"
}

[ "$#" -eq 2 ] || {
  printf 'usage: find-scripts.sh all|glob|unmarked DIR\n' >&2
  exit 2
}
mode=$1
dir=$2
case $mode in
  all | glob | unmarked) ;;
  *)
    printf 'find-scripts.sh: unknown mode: %s\n' "$mode" >&2
    exit 2
    ;;
esac
[ -d "$dir" ] || {
  printf 'find-scripts.sh: not a directory: %s\n' "$dir" >&2
  exit 2
}

found=$(find "$dir" -name .git -prune -o -type f -print)
[ -n "$found" ] || exit 0
sorted=$(printf '%s\n' "$found" | LC_ALL=C sort)
while IFS= read -r file; do
  first=$(first_line "$file")
  case $mode in
    all)
      shell=$(shebang_shell "$first")
      if [ -n "$shell" ]; then
        printf '%s\n' "$file"
      fi
      ;;
    glob)
      case $file in
        *.sh) printf '%s\n' "$file" ;;
        *) ;;
      esac
      ;;
    unmarked)
      case $file in
        *.sh)
          case $first in
            '#!'*) ;;
            *) printf '%s\n' "$file" ;;
          esac
          ;;
        *) ;;
      esac
      ;;
    *) ;;
  esac
done <<EOF
$sorted
EOF
