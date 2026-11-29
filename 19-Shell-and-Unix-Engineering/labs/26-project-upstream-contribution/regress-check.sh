#!/bin/sh
# regress-check.sh TEST OLD NEW: accept a regression test only if it fails on OLD and passes on NEW.
# TEST is run as "TEST TOOL"; exit 0 means pass. This is the rule "add at least one test that fails
# without the patch, but that succeeds once your patch is applied" (coreutils HACKING, Add tests).
# Exit status: 0 accepted, 1 the test passes on OLD, 2 the test fails or cannot run on NEW, 3 usage.
set -u

if [ "$#" -ne 3 ]; then
  echo "usage: regress-check.sh TEST OLD NEW" >&2
  exit 3
fi
test_cmd=$1
old=$2
new=$3

"$test_cmd" "$old" >/dev/null 2>&1 </dev/null
old_rc=$?
"$test_cmd" "$new" >/dev/null 2>&1 </dev/null
new_rc=$?

case $old_rc in
  0) old_word=pass ;;
  *) old_word=FAIL ;;
esac
case $new_rc in
  0) new_word=pass ;;
  *) new_word=FAIL ;;
esac
echo "old: $old_word (exit $old_rc)"
echo "new: $new_word (exit $new_rc)"

case $new_rc in
  0) ;;
  126 | 127)
    echo "rejected: the test cannot run (exit $new_rc)"
    exit 2
    ;;
  *)
    echo "rejected: the test fails with the fix"
    exit 2
    ;;
esac
case $old_rc in
  0)
    echo "rejected: the test passes without the fix, so it proves nothing"
    exit 1
    ;;
  126 | 127)
    echo "rejected: the test cannot run on the old tool (exit $old_rc)"
    exit 2
    ;;
  *) echo "accepted: the test fails without the fix and passes with it" ;;
esac
