#!/bin/sh
# legacy-sizes.sh DIR: print "SIZE NAME" for each visible entry of DIR in C-locale order.
# A fixture shaped like real glue code: it parses `ls`, relies on word splitting,
# strips `wc` padding with `tr`, and never looks at an exit status.
dir=$1
# shellcheck disable=SC2045 # the fixture iterates over ls output on purpose: that is the legacy bug
for f in $(LC_ALL=C ls "$dir"); do
  # shellcheck disable=SC2312 # ignoring the status of wc is the other legacy bug the fixture keeps
  size=$(wc -c <"$dir/$f" | tr -d ' ')
  echo "$size $f"
done
