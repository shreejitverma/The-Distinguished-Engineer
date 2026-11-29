#!/bin/sh
# userland_map.sh: probe where GNU, BSD (macOS), BusyBox, and uutils utilities differ.
# Usage: userland_map.sh flavor TOOL
#        userland_map.sh awk_paragraph AWK_COMMAND [ARG...]
#        userland_map.sh (sed_inplace|sed_regex|find_ops|base64) PARENT_DIR
# Every value printed is computed by running the tool; the only constants are labels.
# The probes create their files in a fresh directory made with mktemp -d under PARENT_DIR
# and never delete anything; the caller owns PARENT_DIR.
set -eu

# impl_of TOOL: classify TOOL from its own banner or usage text, never from uname.
# gnu, busybox, uutils, bsd (FreeBSD or macOS), or unknown.
impl_of() {
  banner=$({
    "$1" --version || true
    "$1" --help || true
  } 2>&1 </dev/null) || true
  case $banner in
    *BusyBox*) echo busybox ;;
    *uutils*) echo uutils ;;
    *"GNU "*) echo gnu ;;
    *FreeBSD* | *"illegal option"* | *"unknown option"* | *"unrecognized option"* | *"usage: "*) echo bsd ;;
    *) echo unknown ;;
  esac
}

# edited FILE: ok when the in-place edit turned the line "a" into "b", else fail.
edited() {
  if [ "$(cat "$1")" = b ]; then
    echo ok
  else
    echo fail
  fi
}

# decodes FLAG: ok when "base64 FLAG" turns "aGVsbG8=" back into "hello".
decodes() {
  if out=$(printf 'aGVsbG8=\n' | base64 "$1" 2>/dev/null) && [ "$out" = hello ]; then
    echo ok
  else
    echo fail
  fi
}

mode=${1:?usage: userland_map.sh MODE ARG...}
case $mode in
  flavor)
    impl_of "${2:?usage: userland_map.sh flavor TOOL}"
    exit 0
    ;;
  awk_paragraph)
    shift
    # POSIX paragraph mode: with RS empty, newline is also a field separator whatever FS is.
    printf 'a:b\nc\n\nd\n' | "$@" 'BEGIN { RS = ""; FS = ":" } NR == 1 { print "nf=" NF }'
    exit 0
    ;;
esac

parent=${2:?usage: userland_map.sh MODE PARENT_DIR}
work=$(mktemp -d "$parent/umap.XXXXXX") || exit 99
cd "$work" || exit 99

case $mode in
  sed_inplace)
    # The same edit in the three spellings of -i, judged by the file content afterwards.
    printf 'a\n' >f
    sed -i 's/a/b/' f >/dev/null 2>&1 || true
    echo "gnu_form=$(edited f)"
    printf 'a\n' >f
    sed -i '' 's/a/b/' f >/dev/null 2>&1 || true
    echo "bsd_form=$(edited f)"
    printf 'a\n' >f
    sed -i.bak 's/a/b/' f >/dev/null 2>&1 || true
    echo "suffix_form=$(edited f)"
    if [ -f f.bak ]; then
      echo "suffix_backup=$(cat f.bak)"
    else
      echo "suffix_backup=none"
    fi
    printf 'a\n' >f
    sed 's/a/b/' f >f.new && mv f.new f
    echo "redirect_mv=$(edited f)"
    ;;
  sed_regex)
    if out=$(printf 'aa\n' | sed -E 's/a+/X/' 2>/dev/null); then echo "ere_E=$out"; else echo "ere_E=fail"; fi
    if out=$(printf 'aa\n' | sed -r 's/a+/X/' 2>/dev/null); then echo "ere_r=$out"; else echo "ere_r=fail"; fi
    ;;
  find_ops)
    mkdir d
    : >d/one
    : >d/two
    touch -t 202001010000 old
    touch -t 202001020000 new
    echo "newer=$(find . -name new -newer old -print | wc -l | tr -d ' ')"
    echo "print0_names=$(find d -type f -print0 | tr '\000' '\n' | wc -l | tr -d ' ')"
    if out=$(find d -maxdepth 1 -type f 2>/dev/null); then
      echo "maxdepth_files=$(printf '%s\n' "$out" | wc -l | tr -d ' ')"
    else
      echo "maxdepth_files=fail"
    fi
    if out=$(find d -type f -name one -printf '%f\n' 2>/dev/null); then
      echo "printf=$out"
    else
      echo "printf=no"
    fi
    ;;
  base64)
    # 69 input bytes encode to 92 characters, so a 76-column wrap shows as a first line of 76.
    head -c 69 /dev/zero | tr '\000' a >in
    echo "first_line=$(base64 <in | awk 'NR == 1 { print length($0) }')"
    echo "decode_d=$(decodes -d)"
    echo "decode_D=$(decodes -D)"
    echo "decode_long=$(decodes --decode)"
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 1
    ;;
esac
