#!/bin/sh
# lock.sh ACTION PATH: the two lock primitives a shell can use without flock(1).
#   acquire LOCKDIR  mkdir(2) is atomic: exactly one caller creates the directory.
#   check LOCKDIR    report free, held:PID, or stale:PID (owner no longer exists); never takes over.
#   create FILE      noclobber open: `: >FILE` under `set -C` is open(O_CREAT|O_EXCL) (POSIX.1-2024 XCU 2.7.2).
#   force FILE       `>|` overrides noclobber, so it is not a lock.
# Usage: lock.sh acquire|check|create|force PATH
action=${1-} target=${2-}
case $action in
  acquire)
    if mkdir "$target" 2>/dev/null; then
      echo "$$" >"$target/pid"
      echo acquired
    else
      echo busy
      exit 1
    fi
    ;;
  check)
    if [ ! -d "$target" ]; then
      echo free
    else
      owner=$(cat "$target/pid" 2>/dev/null)
      if [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null; then
        echo "held:$owner"
      else
        echo "stale:$owner"
      fi
    fi
    ;;
  create)
    # The subshell matters: a failed redirection on the special built-in `:` ends the shell that runs it.
    if (
      set -C
      : >"$target"
    ) 2>/dev/null; then
      echo created
    else
      echo exists
      exit 1
    fi
    ;;
  force)
    (
      set -C
      : >|"$target"
    ) && echo overwritten
    ;;
  *)
    echo "usage: lock.sh acquire|check|create|force PATH" >&2
    exit 2
    ;;
esac
