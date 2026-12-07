#!/usr/bin/env bash
# bash-hash-probe: bash's extensions to command hashing, observed through behavior.
# Usage: bash-hash-probe.sh MODE DIR
#   MODE hits     the `hits` counter: which operations increment it
#   MODE chkdot   a remembered location is overridden by a later ./tool when `.` precedes it in PATH
#   MODE cmds     the BASH_CMDS associative array (bash 4 and later) mirrors the table
#   MODE pin      `hash -p` stores a location without checking it
#   MODE reuse    `hash -l` prints re-enterable commands
#   MODE disabled `set +h` turns the table off
#   MODE edge     what `hash` does with an unknown name, a builtin, and a name containing a slash
# DIR is an existing scratch directory; the probe creates DIR/A, DIR/B and DIR/W under it.
# In a shell that is not bash every mode prints bash=no and exits 0, so the matrix can assert absence.
# The bash-only syntax sits in eval strings so that other shells can still parse this file.

mode=${1-}
dir=${2-}
[ -d "$dir" ] || {
  echo "usage: bash-hash-probe.sh MODE DIR" >&2
  exit 2
}

if [ -z "${BASH_VERSION-}" ]; then
  echo bash=no
  exit 0
fi
echo bash=yes

# mk DIR LABEL: create DIR/tool, an executable script that prints LABEL.
mk() {
  mkdir -p "$1" || exit 2
  printf '#!/bin/sh\necho %s\n' "$2" >"$1/tool" || exit 2
  chmod +x "$1/tool" || exit 2
}

# report_hits KEY: print KEY=<the hits column of the entry for DIR/A/tool>.
report_hits() {
  listing=$(hash)
  hits=$(printf '%s\n' "$listing" | awk -v p="$dir/A/tool" '$2 == p { print $1 }')
  printf '%s=%s\n' "$1" "$hits"
}

# report_entry KEY NAME: print KEY=<the output of `hash -t NAME`, stderr included>.
report_entry() {
  entry=$(hash -t "$2" 2>&1)
  printf '%s=%s\n' "$1" "$entry"
}

# kv KEY FILE: print KEY=<first line of FILE>.
kv() {
  line=
  read -r line <"$2" || :
  printf '%s=%s\n' "$1" "$line"
}

mk "$dir/A" tool-A
mk "$dir/B" tool-B
mkdir -p "$dir/W"
PATH=$dir/A:$dir/B:/usr/bin:/bin

case $mode in
  hits)
    hash -r
    tool >/dev/null
    report_hits after_1_run
    tool >/dev/null
    tool >/dev/null
    report_hits after_3_runs
    type tool >/dev/null
    report_hits after_type
    hash -t tool >/dev/null
    report_hits after_hash_t
    command -v tool >/dev/null
    report_hits after_command_v
    hash tool
    report_hits after_hash_name
    tool >/dev/null
    report_hits after_run_after_hash_name
    ;;
  chkdot)
    cd "$dir/W" || exit 2
    rm -f tool
    PATH=.:$dir/A:/usr/bin:/bin
    hash -r
    tool >"$dir/out1"
    mk "$dir/W" tool-DOT
    tool >"$dir/out2"
    rm -f "$dir/W/tool"
    tool >"$dir/out3"
    report_entry entry tool
    kv before_dot_copy "$dir/out1"
    kv with_dot_copy "$dir/out2"
    kv after_dot_copy_removed "$dir/out3"
    ;;
  cmds)
    bash_major=0
    eval 'bash_major=${BASH_VERSINFO[0]}'
    if [ "$bash_major" -lt 4 ]; then
      echo cmds=unsupported
      exit 0
    fi
    hash -r
    tool >/dev/null
    eval 'printf "read=%s\n" "${BASH_CMDS[tool]}"'
    eval 'BASH_CMDS[pinned]=/bin/echo'
    report_entry inserted pinned
    eval 'unset "BASH_CMDS[pinned]"'
    report_entry after_unset pinned
    ;;
  pin)
    hash -r
    hash -p "$dir/nonexistent" ghost
    printf 'pin_status=%s\n' "$?"
    report_entry entry ghost
    out=$(ghost 2>&1)
    printf 'run_status=%s\n' "$?"
    case $out in
      *"No such file or directory"*) echo run_message=enoent ;;
      *"command not found"*) echo run_message=notfound ;;
      *) echo "run_message=other:$out" ;;
    esac
    # The hashed name becomes argv[0], so a multi-call binary such as BusyBox sees "myecho".
    hash -p /bin/echo myecho
    pinned=$(myecho pinned 2>&1)
    printf 'run_pinned=%s\n' "$pinned"
    ;;
  reuse)
    hash -r
    tool >/dev/null
    saved=$(hash -l)
    printf 'listing=%s\n' "$saved"
    hash -r
    gone=$(hash -t tool 2>&1)
    printf 'after_flush=%s\n' "${gone##*: }"
    eval "$saved"
    report_entry after_reload tool
    ;;
  disabled)
    set +h
    hash -r 2>/dev/null
    tool >/dev/null
    msg=$(hash 2>&1)
    printf 'hash_status=%s\n' "$?"
    printf 'hash_message=%s\n' "${msg##*: }"
    set -h
    hash -r
    tool >/dev/null
    report_hits enabled_again
    ;;
  edge)
    hash -r
    hash no_such_command_xyz 2>/dev/null
    printf 'unknown_status=%s\n' "$?"
    hash cd
    printf 'builtin_status=%s\n' "$?"
    hash /bin/ls
    printf 'slash_status=%s\n' "$?"
    listing=$(hash 2>&1)
    printf 'table_now=%s\n' "$listing"
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
