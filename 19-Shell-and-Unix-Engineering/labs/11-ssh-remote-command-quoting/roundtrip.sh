#!/bin/sh
# roundtrip: send a battery of hostile strings to printarg.sh through fakessh two ways and report
# which survive. "quoted" builds the remote line with sq_quote; "naive" pastes the value in as the
# argument list of ssh does. Prints one line per string: NAME quoted=ok|BAD naive=ok|BAD.
# Usage: roundtrip.sh SCRATCH_DIR   (SCRATCH_DIR must be an existing, empty, test-owned directory)
set -u
dir=$1
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=SCRIPTDIR/sq.sh
. "$here/sq.sh"
fakessh=$here/fakessh.sh
printarg=$here/printarg.sh
cd "$dir" || exit 2
nl='
'
tab=$(printf '\t')

try() {
  name=$1
  value=$2
  printf '%s' "$value" >"$dir/expected"
  cmd=$(sq_cmd "$printarg" "$value") || return 1
  "$fakessh" host "$cmd" >"$dir/quoted" 2>/dev/null </dev/null
  qstatus=$?
  "$fakessh" host "$printarg" "$value" >"$dir/naive" 2>/dev/null </dev/null
  nstatus=$?
  qres=BAD
  nres=BAD
  if [ "$qstatus" -eq 0 ] && cmp -s "$dir/expected" "$dir/quoted"; then
    qres=ok
  fi
  if [ "$nstatus" -eq 0 ] && cmp -s "$dir/expected" "$dir/naive"; then
    nres=ok
  fi
  printf '%s quoted=%s naive=%s\n' "$name" "$qres" "$nres"
}

try plain abc
try space 'a b'
try empty ''
try squote "it's"
try three-squotes "'''"
try dquote '"q"'
try semicolon 'x;y'
# shellcheck disable=SC2016 # literal text, not an expansion
try dollar-paren '$(echo INJECTED)'
# shellcheck disable=SC2016 # literal text, not an expansion
try backtick '`echo INJECTED`'
try backslash 'a\b'
try hash '#c'
try tilde '~'
try bang '!x'
try dash-n '-n'
try leading-space ' x'
try tab "a${tab}b"
try newline "a${nl}b"
try trailing-newline "x${nl}"
try star '*'
try redirect 'a>b'
