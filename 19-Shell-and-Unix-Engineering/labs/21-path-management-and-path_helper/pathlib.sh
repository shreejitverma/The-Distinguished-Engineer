#!/bin/sh
# pathlib.sh: edit PATH in POSIX sh with parameter expansion only (no fork, no eval, no IFS, no globbing).
# Source it with: . /path/to/pathlib.sh
#
# Policy, stated once:
#   - an entry must be an absolute directory name without a colon, so an empty entry, a relative entry,
#     a literal "~" and a colon can never be introduced;
#   - every function removes empty entries from PATH as it rebuilds it, because an empty entry is the
#     legacy spelling of the current directory (POSIX.1-2024 XBD 8.3);
#   - entries are compared as exact strings, with no trailing-slash or symlink normalisation;
#   - the functions use only case, keywords, and special builtins, never [ or test: yash finds [, test,
#     echo, and printf only while PATH holds such a file, and these functions run while PATH is being
#     repaired (measured with yash 2.58.1 in the shell matrix).
#
# Functions: path_has DIR, path_prepend DIR, path_append DIR, path_remove DIR, path_clean,
# path_foreach CALLBACK [VALUE].

# path__build REMOVE DIR EMPTIES DEDUPE: rebuild $PATH entry by entry into path__out and count them in path__n.
# REMOVE is "remove" to drop every entry equal to DIR; EMPTIES is "drop" to drop empty entries;
# DEDUPE is "dedupe" to keep only the first occurrence of an entry.
# The trailing colon added to PATH is a sentinel: each pass takes the text before the first colon,
# so "a:b" yields a and b, and "" or "a:" still yield their empty entry.
path__build() {
  path__out=
  path__n=0
  path__rest=$PATH:
  while :; do
    case $path__rest in
      '') break ;;
      *) ;;
    esac
    path__head=${path__rest%%:*}
    path__rest=${path__rest#*:}
    case $3,$path__head in
      drop,) continue ;;
      *) ;;
    esac
    case $1 in
      remove)
        case $path__head in
          "$2") continue ;;
          *) ;;
        esac
        ;;
      *) ;;
    esac
    case $4,$path__n in
      dedupe,0) ;;
      dedupe,*)
        case ":$path__out:" in
          *":$path__head:"*) continue ;;
          *) ;;
        esac
        ;;
      *) ;;
    esac
    case $path__n in
      0) path__out=$path__head ;;
      *) path__out=$path__out:$path__head ;;
    esac
    path__n=$((path__n + 1))
  done
}

# path__valid DIR: succeed for an absolute directory name that has no colon.
path__valid() {
  case $1 in
    *:*) return 1 ;;
    /*) return 0 ;;
    *) return 1 ;;
  esac
}

# path_has DIR: succeed when DIR is exactly one of the entries of PATH.
path_has() {
  case ":$PATH:" in
    *":$1:"*) return 0 ;;
    *) return 1 ;;
  esac
}

# path_prepend DIR: put DIR first; an existing copy is moved, so the entry is never duplicated.
path_prepend() {
  path__valid "$1" || return 1
  path__build remove "$1" drop none
  case $path__n in
    0) PATH=$1 ;;
    *) PATH=$1:$path__out ;;
  esac
}

# path_append DIR: add DIR last unless it is already an entry (an existing entry keeps its place).
path_append() {
  path__valid "$1" || return 1
  if path_has "$1"; then
    return 0
  fi
  path__build keep "" drop none
  case $path__n in
    0) PATH=$1 ;;
    *) PATH=$path__out:$1 ;;
  esac
}

# path_remove DIR: delete every entry exactly equal to DIR.
path_remove() {
  path__build remove "$1" drop none
  PATH=$path__out
}

# path_clean: drop empty entries and keep only the first occurrence of each entry.
path_clean() {
  path__build keep "" drop dedupe
  PATH=$path__out
}

# path_foreach CALLBACK [VALUE]: call CALLBACK INDEX ENTRY for each entry of VALUE (default PATH), 1-based,
# in the current shell so the callback can update variables. An empty entry is passed as an empty string.
path_foreach() {
  path__cb=$1
  case $# in
    0 | 1) path__rest=$PATH: ;;
    *) path__rest=$2: ;;
  esac
  path__i=0
  while :; do
    case $path__rest in
      '') break ;;
      *) ;;
    esac
    path__head=${path__rest%%:*}
    path__rest=${path__rest#*:}
    path__i=$((path__i + 1))
    "$path__cb" "$path__i" "$path__head"
  done
}
