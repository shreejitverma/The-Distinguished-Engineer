#!/bin/sh
# userdata-type: a model of how cloud-init types a user-data blob.
# Mirrors convert_string() in cloudinit/user_data.py (MIME sniff) and
# type_from_starts_with() in cloudinit/handlers/__init__.py (prefix table), cloud-init 26.2.
# Simplifications: no gzip step, ASCII whitespace only for the lstrip, first 64 bytes only.
# Usage: userdata-type.sh FILE
# Prints one of: mime, a content type such as text/x-shellscript, or unhandled.
set -eu

if [ "$#" -ne 1 ]; then
  echo "usage: $0 FILE" >&2
  exit 2
fi

# convert_string(): the blob is treated as a MIME message when "mime-version:" appears
# anywhere in its first 4096 bytes, compared in lower case.
if head -c 4096 "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | grep -q 'mime-version:'; then
  echo mime
  exit 0
fi

# type_from_starts_with(): lower-case, lstrip, then the longest matching prefix wins.
head=$(head -c 64 "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | tr -d '\000')
# Python's ASCII white space, spelled out: posh has no [[:space:]] class in patterns.
# The newline comes first because $( ) strips trailing newlines.
ws=$(printf '\n\t\v\f\r ')
while :; do
  case $head in
    [$ws]*) head=${head#?} ;;
    *) break ;;
  esac
done

# Longest prefix first, exactly the order of INCLUSION_SRCH.
case $head in
  text/x-shellscript-per-instance*) echo text/x-shellscript-per-instance ;;
  text/x-shellscript-per-boot*) echo text/x-shellscript-per-boot ;;
  text/x-shellscript-per-once*) echo text/x-shellscript-per-once ;;
  '#cloud-config-archive'*) echo text/cloud-config-archive ;;
  '#cloud-config-jsonp'*) echo text/cloud-config-jsonp ;;
  '## template: jinja'*) echo text/jinja2 ;;
  '#cloud-boothook'*) echo text/cloud-boothook ;;
  '#include-once'*) echo text/x-include-once-url ;;
  '#part-handler'*) echo text/part-handler ;;
  '#cloud-config'*) echo text/cloud-config ;;
  '#include'*) echo text/x-include-url ;;
  '#!'*) echo text/x-shellscript ;;
  *) echo unhandled ;;
esac
