#!/bin/sh
# pathlib.sh: edit PATH in POSIX sh with parameter expansion only (no fork, no eval, no IFS, no globbing).
# Source it with: . /path/to/pathlib.sh
#
# Policy, stated once:
#   - an entry must be an absolute directory name without a colon, so an empty entry, a relative entry,
#     a literal "~" and a colon can never be introduced;
#   - every function removes empty entries from PATH as it rebuilds it, because an empty entry is the
#     legacy spelling of the current directory (POSIX.1-2024 XBD 8.3);
#   - entries are compared as exact strings, with no trailing-slash or symlink normalisation.
#
# Functions: path_has DIR, path_prepend DIR, path_append DIR, path_remove DIR, path_clean,
# path_foreach CALLBACK [VALUE].

# path__build REMOVE DIR EMPTIES DEDUPE: rebuild $PATH entry by entry into path__out and count them in path__n.
# REMOVE is "remove" to drop every entry equal to DIR; EMPTIES is "drop" to drop empty entries;
# DEDUPE is "dedupe" to keep only the first occurrence of an entry.
path__build() {
  path__out=
  path__n=0
  path__rest=$PATH
  path__more=1
  while [ "$path__more" -eq 1 ]; do
    case $path__rest in
      *:*)
        path__head=${path__rest%%:*}
        path__rest=${path__rest#*:}
        ;;
      *)
        path__head=$path__rest
        path__rest=
        path__more=0
        ;;
    esac
    if [ -z "$path__head" ] && [ "$3" = drop ]; then
      continue
    fi
    if [ "$1" = remove ] && [ "$path__head" = "$2" ]; then
      continue
    fi
    if [ "$4" = dedupe ] && [ "$path__n" -gt 0 ]; then
      case ":$path__out:" in
        *":$path__head:"*) continue ;;
        *) ;;
      esac
    fi
    if [ "$path__n" -eq 0 ]; then
      path__out=$path__head
    else
      path__out=$path__out:$path__head
    fi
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
  if [ "$path__n" -eq 0 ]; then
    PATH=$1
  else
    PATH=$1:$path__out
  fi
}

# path_append DIR: add DIR last unless it is already an entry (an existing entry keeps its place).
path_append() {
  path__valid "$1" || return 1
  if path_has "$1"; then
    return 0
  fi
  path__build keep "" drop none
  if [ "$path__n" -eq 0 ]; then
    PATH=$1
  else
    PATH=$path__out:$1
  fi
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
  if [ "$#" -ge 2 ]; then
    path__rest=$2
  else
    path__rest=$PATH
  fi
  path__i=0
  path__more=1
  while [ "$path__more" -eq 1 ]; do
    case $path__rest in
      *:*)
        path__head=${path__rest%%:*}
        path__rest=${path__rest#*:}
        ;;
      *)
        path__head=$path__rest
        path__rest=
        path__more=0
        ;;
    esac
    path__i=$((path__i + 1))
    "$path__cb" "$path__i" "$path__head"
  done
}
