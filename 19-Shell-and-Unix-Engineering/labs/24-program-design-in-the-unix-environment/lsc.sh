#!/bin/sh
# lsc: the paper's Berkeley ls in miniature - it columnates only when its output is a terminal.
# The paper calls this adjustment "distasteful" and "unique"; this script is the specimen.
# Usage: lsc.sh DIR
# Needs columns.sh next to it. Prints one name per line unless standard output is a terminal.
here=$(dirname "$0")
# shellcheck disable=SC2012 # ls is the subject of this specimen, as in the paper
if [ -t 1 ]; then
  ls -1 "$1" | "$here/columns.sh" 3
else
  ls -1 "$1"
fi
