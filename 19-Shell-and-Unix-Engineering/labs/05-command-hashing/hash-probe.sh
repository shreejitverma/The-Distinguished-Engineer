#!/bin/sh
# hash-probe: observe a shell's command-location hash table through behavior.
# Usage: hash-probe.sh MODE DIR [ARG]
#   MODE listed DIR              run an external command, report whether `hash` lists its location
#   MODE shadow DIR FLUSH        FLUSH is none, hashr or pathassign: does a later, earlier-in-PATH copy win?
#   MODE stale DIR HOW           HOW is default, checkhash or posix: a remembered file is deleted, what runs?
#   MODE contexts DIR            which execution contexts leave an entry in this shell's table
#   MODE temppath DIR            a PATH assignment prefix must bypass the remembered location
#   MODE child DIR               `hash -r` run by an external process leaves this shell's table alone
# DIR is an existing scratch directory.
# The probe creates DIR/A, DIR/B and DIR/S with a script named `tool` and removes only those files.
# Every output line is KEY=VALUE.

mode=${1-}
dir=${2-}
arg=${3-}
[ -d "$dir" ] || {
  echo "usage: hash-probe.sh MODE DIR [ARG]" >&2
  exit 2
}

# mk DIR LABEL: create DIR/tool, an executable script that prints LABEL.
mk() {
  mkdir -p "$1" || exit 2
  printf '#!/bin/sh\necho %s\n' "$2" >"$1/tool" || exit 2
  chmod +x "$1/tool" || exit 2
}

# kv KEY FILE: print KEY=<first line of FILE>.
kv() {
  line=
  read -r line <"$2" || :
  printf '%s=%s\n' "$1" "$line"
}

has_hash() {
  command -v hash >/dev/null 2>&1
}

# forget_all: `hash -r` where the shell has a hash utility (posh does not).
forget_all() {
  if has_hash; then
    hash -r
  fi
}

# report_listing KEY PATH: print KEY=yes when the output of `hash` mentions PATH, KEY=no when it
# does not, and KEY=n/a when the shell has no hash utility.
report_listing() {
  if ! has_hash; then
    printf '%s=n/a\n' "$1"
    return 0
  fi
  listing=$(hash 2>&1)
  case $listing in
    *"$2"*) printf '%s=yes\n' "$1" ;;
    *) printf '%s=no\n' "$1" ;;
  esac
}

case $mode in
  listed)
    mk "$dir/A" tool-A
    PATH=$dir/A:/usr/bin:/bin
    tool >/dev/null
    if has_hash; then
      echo hash_utility=present
    else
      echo hash_utility=absent
    fi
    report_listing listed "$dir/A/tool"
    forget_all
    report_listing listed_after_hash_r "$dir/A/tool"
    ;;
  shadow)
    mk "$dir/A" tool-A
    mkdir -p "$dir/S"
    rm -f "$dir/S/tool"
    PATH=$dir/S:$dir/A:/usr/bin:/bin
    tool >"$dir/out1"
    case $arg in
      none) ;;
      hashr) forget_all ;;
      pathassign)
        # shellcheck disable=SC2269 # the self-assignment is the point: it flushes the table
        PATH=$PATH
        ;;
      *) exit 2 ;;
    esac
    mk "$dir/S" tool-S
    tool >"$dir/out2"
    kv first "$dir/out1"
    kv second "$dir/out2"
    rm -f "$dir/S/tool"
    ;;
  stale)
    mk "$dir/A" tool-A
    mk "$dir/B" tool-B
    PATH=$dir/A:$dir/B:/usr/bin:/bin
    tool >"$dir/out1"
    rm -f "$dir/A/tool"
    case $arg in
      default) ;;
      checkhash)
        if [ -n "${BASH_VERSION-}" ]; then
          eval 'shopt -s checkhash'
        fi
        ;;
      posix)
        if [ -n "${BASH_VERSION-}" ]; then
          eval 'set -o posix'
        fi
        ;;
      *) exit 2 ;;
    esac
    tool >"$dir/out2" 2>&1
    st=$?
    out=
    read -r out <"$dir/out2" || :
    case $out in
      tool-B) ran=B ;;
      *) ran=none ;;
    esac
    kv first "$dir/out1"
    printf 'ran=%s\n' "$ran"
    printf 'status=%s\n' "$st"
    report_listing stale_entry_kept "$dir/A/tool"
    rm -f "$dir/B/tool"
    ;;
  contexts)
    mk "$dir/A" tool-A
    PATH=$dir/A:/usr/bin:/bin
    for ctx in plain group subshell cmdsub pipeline background; do
      forget_all
      case $ctx in
        plain) tool >/dev/null ;;
        group) { tool; } >/dev/null ;;
        subshell) (tool >/dev/null) ;;
        cmdsub)
          captured=$(tool)
          : "$captured"
          ;;
        pipeline) tool | cat >/dev/null ;;
        background)
          tool >/dev/null &
          wait
          ;;
        *) exit 2 ;;
      esac
      report_listing "$ctx" "$dir/A/tool"
    done
    ;;
  temppath)
    mk "$dir/A" tool-A
    mk "$dir/B" tool-B
    PATH=$dir/A:/usr/bin:/bin
    tool >"$dir/out1"
    PATH=$dir/B:$PATH tool >"$dir/out2"
    tool >"$dir/out3"
    kv plain "$dir/out1"
    kv with_prefix "$dir/out2"
    kv after_prefix "$dir/out3"
    ;;
  child)
    mk "$dir/A" tool-A
    PATH=$dir/A:/usr/bin:/bin
    tool >/dev/null
    report_listing listed_before "$dir/A/tool"
    env sh -c 'hash -r' >/dev/null 2>&1 || :
    report_listing listed_after_child_hash_r "$dir/A/tool"
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
