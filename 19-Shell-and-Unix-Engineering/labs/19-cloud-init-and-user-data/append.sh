#!/bin/sh
# append: append TEXT as a line to FILE, then exit with STATUS (default 0).
# A command for the per.sh tests to run, so each test can count how often it ran.
# Usage: append.sh TEXT FILE [STATUS]
printf '%s\n' "$1" >>"$2"
exit "${3:-0}"
