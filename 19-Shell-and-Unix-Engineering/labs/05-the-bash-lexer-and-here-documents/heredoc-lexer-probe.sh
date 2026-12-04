#!/bin/sh
# heredoc-lexer-probe: small probes of when a shell reads, stores and expands a here-document.
# Every line it prints is computed from what the shell under test really did.
# Usage: heredoc-lexer-probe.sh order|lazy|late|delims|nested
#   order   two operators on one line: the first body belongs to the first operator
#   lazy    a body is read, but never expanded, when its command does not run
#   late    a body inside a function is expanded each time the function runs
#   delims  which spellings of the delimiter word turn expansion off
#   nested  a here-document inside a command substitution inside another body
mode=${1:?usage: heredoc-lexer-probe.sh order|lazy|late|delims|nested}
case $mode in
  order)
    # The second operator is on the same line as the first, so the code is in an eval string:
    # a formatter must not be able to move it to its own line.
    eval 'cat <<A; cat <<B
first
A
second
B'
    ;;
  lazy)
    dir=$(mktemp -d) || exit 1
    marker=$dir/ran
    # shellcheck disable=SC2312 # touch is the observable side effect; its status is not used
    false && cat <<EOF
$(touch "$marker")
EOF
    if [ -e "$marker" ]; then echo "unexecuted: marker=present"; else echo "unexecuted: marker=absent"; fi
    # shellcheck disable=SC2312 # same side effect as above
    true && cat <<EOF >/dev/null
$(touch "$marker")
EOF
    if [ -e "$marker" ]; then echo "executed: marker=present"; else echo "executed: marker=absent"; fi
    rm -rf "$dir"
    ;;
  late)
    x=1
    show() {
      cat <<EOF
x=$x
EOF
    }
    show
    x=2
    show
    ;;
  delims)
    # shellcheck disable=SC2034 # v is read by the shell that eval starts
    v=VAL
    for spelling in 'EOF' '\EOF' '"EOF"' "'EOF'" 'E"O"F' 'EO\F'; do
      out=$(eval "cat <<$spelling
\$v
EOF")
      # shellcheck disable=SC2016 # the literal text $v is what a quoted delimiter must leave behind
      case $out in
        VAL) result=expanded ;;
        '$v') result=literal ;;
        *) result="unexpected:$out" ;;
      esac
      printf '<<%s -> %s\n' "$spelling" "$result"
    done
    ;;
  nested)
    # shellcheck disable=SC2312 # the inner cat is the point of the probe
    cat <<EOF
$(
      cat <<IN
inner
IN
    )
outer
EOF
    ;;
  *)
    echo "heredoc-lexer-probe.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
