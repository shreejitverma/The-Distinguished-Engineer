#!/bin/sh
# split: count the arguments that one unquoted variable becomes, in this shell and in fish.
# Usage: split.sh
# Prints "sh=N fish=M" for the value "a b".
x='a b'
# shellcheck disable=SC2086,SC2248 # the unquoted expansion is the behavior under test
set -- $x
sh_count=$#
# shellcheck disable=SC2016 # the fish code in single quotes must reach fish unexpanded
fish_count=$("${LAB_FISH:-fish}" --no-config -c 'set x "a b"; count $x')
printf 'sh=%s fish=%s\n' "$sh_count" "$fish_count"
