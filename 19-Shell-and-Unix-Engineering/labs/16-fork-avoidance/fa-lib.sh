#!/bin/sh
# fa-lib: forkless replacements for basename and dirname, sourced with `. ./fa-lib.sh`.
# Each function leaves its answer in REPLY instead of printing it, because printing would force the
# caller to capture it with $(...), which forks a subshell; the point of the library is to avoid that.
# They follow POSIX.1-2024 XCU basename and dirname for every input except an empty string and
# exactly two slashes, for which POSIX leaves the result unspecified or implementation-defined.

# fa_basename STRING [SUFFIX]: the last pathname component, with SUFFIX removed when it is a proper suffix.
fa_basename() {
  _fa_p=$1
  case $_fa_p in
    '')
      REPLY=
      return 0
      ;;
    *[!/]*) ;;
    *)
      REPLY=/
      return 0
      ;;
  esac
  while :; do
    case $_fa_p in
      */) _fa_p=${_fa_p%/} ;;
      *) break ;;
    esac
  done
  _fa_p=${_fa_p##*/}
  if [ "$#" -ge 2 ] && [ -n "$2" ] && [ "$_fa_p" != "$2" ]; then
    _fa_p=${_fa_p%"$2"}
  fi
  REPLY=$_fa_p
}

# fa_dirname STRING: everything but the last pathname component, "." when there is no slash.
fa_dirname() {
  _fa_p=$1
  case $_fa_p in
    '')
      REPLY=.
      return 0
      ;;
    *[!/]*) ;;
    *)
      REPLY=/
      return 0
      ;;
  esac
  while :; do
    case $_fa_p in
      */) _fa_p=${_fa_p%/} ;;
      *) break ;;
    esac
  done
  case $_fa_p in
    */*) _fa_p=${_fa_p%/*} ;;
    *)
      REPLY=.
      return 0
      ;;
  esac
  while :; do
    case $_fa_p in
      */) _fa_p=${_fa_p%/} ;;
      *) break ;;
    esac
  done
  REPLY=${_fa_p:-/}
}
