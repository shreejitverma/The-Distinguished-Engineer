#!/bin/sh
# printarg: print its single argument byte for byte, no newline; exit 64 unless it got exactly one.
# The exit status is what makes a lost or split argument visible, even an empty one.
if [ "$#" -ne 1 ]; then
  exit 64
fi
printf '%s' "$1"
