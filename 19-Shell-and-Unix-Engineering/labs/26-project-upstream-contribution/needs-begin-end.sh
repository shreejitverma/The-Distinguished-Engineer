#!/bin/sh
# needs-begin-end.sh FILE: predicate for ddmin.sh; exit 0 when FILE has both a BEGIN line and an END line.
# The failure needs two lines at once, so no single-line subset reproduces it.
grep -q '^BEGIN$' "$1" && grep -q '^END$' "$1"
