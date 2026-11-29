#!/bin/sh
# linenumber: number the lines of the named files, or of standard input.
# This is the one-line awk program the paper offers in place of cat -n, packaged as a command.
# Usage: linenumber.sh [FILE...]
# Numbering continues across files, as it does for the concatenation cat -n would number.
exec awk '{ print NR "\t" $0 }' "$@"
