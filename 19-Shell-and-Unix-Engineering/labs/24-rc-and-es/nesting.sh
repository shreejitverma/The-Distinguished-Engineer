#!/bin/sh
# nesting.sh: what it costs to nest commands inside the strings that carry them.
# Duff's rc paper (section 28) says the backslashes needed to nest backquotes grow
# exponentially with depth; the es paper's conclusion blames "baroque quoting rules" for
# commands passed around as strings and nested several layers deep.
# Usage: nesting.sh MODE DEPTH
#   bt      nest DEPTH levels of command substitution written with backquotes
#   dollar  nest DEPTH levels written with the dollar-parenthesis form
#   quote   single-quote the string it's DEPTH times, report each size, then unquote with eval
# shellcheck disable=SC1003 # a lone backslash in single quotes is the subject of this probe
bs='\'
bt='`'

# wrap_bt STRING: print STRING escaped so it can sit inside one more pair of backquotes.
wrap_bt() {
  rest=$1
  esc=
  while :; do
    case $rest in
      *["$bs$bt"]*)
        pre=${rest%%["$bs$bt"]*}
        rest=${rest#"$pre"}
        ch=${rest%"${rest#?}"}
        esc=$esc$pre$bs$ch
        rest=${rest#?}
        ;;
      *)
        esc=$esc$rest
        break
        ;;
    esac
  done
  printf '%s' "$esc"
}

# quote_once STRING: print STRING as one single-quoted word.
quote_once() {
  rest=$1
  out=
  while :; do
    case $rest in
      *\'*)
        out=$out${rest%%\'*}"'\\''"
        rest=${rest#*\'}
        ;;
      *)
        out=$out$rest
        break
        ;;
    esac
  done
  printf "'%s'" "$out"
}

# count_bytes CHARS STRING: how many bytes of STRING are in CHARS (a tr set).
count_bytes() {
  n=$(printf '%s' "$2" | tr -cd "$1" | wc -c)
  printf '%s' "$((n + 0))"
}

mode=${1:?usage: nesting.sh MODE DEPTH}
depth=${2:?usage: nesting.sh MODE DEPTH}
case $mode in
  bt)
    cmd='echo x'
    level=1
    while [ "$level" -lt "$depth" ]; do
      cmd="echo $bt$(wrap_bt "$cmd")$bt"
      level=$((level + 1))
    done
    result=$(eval "$cmd")
    # shellcheck disable=SC1003 # tr takes the two-character set backslash-backslash
    slashes=$(count_bytes '\\' "$cmd")
    printf 'depth=%s backslashes=%s result=%s\n' "$depth" "$slashes" "$result"
    ;;
  dollar)
    cmd='echo x'
    level=1
    while [ "$level" -lt "$depth" ]; do
      cmd="echo \$($cmd)"
      level=$((level + 1))
    done
    result=$(eval "$cmd")
    # shellcheck disable=SC1003 # tr takes the two-character set backslash-backslash
    slashes=$(count_bytes '\\' "$cmd")
    printf 'depth=%s backslashes=%s result=%s\n' "$depth" "$slashes" "$result"
    ;;
  quote)
    s="it's"
    level=0
    while :; do
      quotes=$(count_bytes "'" "$s")
      printf 'level=%s bytes=%s quotes=%s\n' "$level" "${#s}" "$quotes"
      [ "$level" -lt "$depth" ] || break
      s=$(quote_once "$s")
      level=$((level + 1))
    done
    r=$s
    while [ "$level" -gt 0 ]; do
      r=$(eval "printf '%s' $r")
      level=$((level - 1))
    done
    printf 'roundtrip=%s\n' "$r"
    ;;
  *)
    echo "nesting.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
