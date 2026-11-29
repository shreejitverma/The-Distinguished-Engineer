#!/bin/sh
# params.sh MODE KEY FILE: print the lines of FILE whose first tab-separated field is exactly KEY,
# passing KEY to the tool as data and never as program text.
#   awk: KEY travels in the environment (ENVIRON), because -v would process backslash escapes.
#   jq:  KEY travels through --arg, which always binds a string.
#   sed: KEY is escaped for a basic regular expression; a newline cannot be escaped, so it is refused.
set -eu

[ "$#" -eq 3 ] || {
  echo "usage: params.sh awk|jq|sed KEY FILE" >&2
  exit 2
}
mode=$1 key=$2 file=$3
tab=$(printf '\t')
nl='
'

case $mode in
  awk)
    # Both sides get "" appended: a field and an ENVIRON value that look numeric would compare as numbers.
    KEY=$key awk -F "$tab" 'BEGIN { key = ENVIRON["KEY"] } $1 "" == key ""' "$file"
    ;;
  jq)
    jq -rR --arg key "$key" 'select(split("\t")[0] == $key)' "$file"
    ;;
  sed)
    case $key in
      *"$nl"*)
        echo "params.sh: a key containing a newline cannot be matched with sed" >&2
        exit 2
        ;;
      *) ;;
    esac
    # Escape the characters that are special in a BRE or end the address: [ ] \ . * ^ $ /
    esc=$(printf '%s\n' "$key" | sed 's/[][\\.*^$/]/\\&/g')
    sed -n "/^${esc}${tab}/p" "$file"
    ;;
  *)
    echo "params.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
