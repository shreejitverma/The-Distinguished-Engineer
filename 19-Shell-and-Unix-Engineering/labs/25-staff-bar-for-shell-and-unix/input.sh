#!/bin/sh
# input.sh MODE [DIR]: untrusted or empty values become code or options unless guarded.
#   empty-glob   `"$dir"/*` with an empty $dir is `/*`, the root directory.
#   guarded      `${dir:?}` ends the shell instead (POSIX.1-2024 XCU 2.6.2).
#   option DIR   a file named -n becomes cat's option under `cat *`; `cat ./*` is safe.
# Usage: input.sh empty-glob | guarded | option DIR
LC_ALL=C
export LC_ALL
case ${1-} in
  empty-glob)
    dir=
    set -- "$dir"/*
    case $1 in
      /*)
        if [ "$#" -gt 3 ]; then many=yes; else many=no; fi
        echo "expands-to-root count-over-3=$many"
        ;;
      *) echo "no-root" ;;
    esac
    ;;
  guarded)
    dir=
    set -- "${dir:?dir is empty}"/*
    echo reached
    ;;
  option)
    [ -d "${2-}" ] || {
      echo "usage: input.sh option DIR" >&2
      exit 2
    }
    cd "$2" || exit 1
    printf 'x\n' >./-n
    printf 'line1\n' >./a
    echo "--- cat *"
    # shellcheck disable=SC2035 # the unsafe glob is the point of this probe
    /bin/cat *
    echo "--- cat ./*"
    /bin/cat ./*
    ;;
  *)
    echo "usage: input.sh empty-glob|guarded|option DIR" >&2
    exit 2
    ;;
esac
