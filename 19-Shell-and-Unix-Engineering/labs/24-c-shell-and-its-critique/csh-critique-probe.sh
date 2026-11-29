#!/bin/sh
# Bourne-side answers to the csh critique: each mode runs one construct that csh cannot express.
# Usage: csh-critique-probe.sh MODE
# Modes: stderr-split stderr-pipe short-circuit compound-pipe function trap quoting heredoc noclobber
# Every line printed is computed from what the shell under test really did.
set -u

mode=${1-}
d=$(mktemp -d) || exit 1
trap 'rm -rf "$d"' EXIT
nl='
'

emit() {
  printf 'out\n'
  printf 'err\n' >&2
}

case $mode in
  stderr-split)
    # POSIX XCU 2.7: any descriptor can be redirected on its own; csh only has >& (both at once).
    emit >"$d/out" 2>"$d/err"
    got_out=$(cat "$d/out")
    got_err=$(cat "$d/err")
    printf 'stdout=<%s> stderr=<%s>\n' "$got_out" "$got_err"
    # In csh, `echo x >&2` means "stdout and stderr to a file named 2".
    (
      cd "$d" || exit 1
      {
        echo x >&2
      } 2>/dev/null
      if [ -e 2 ]; then
        printf 'file-named-2=created\n'
      else
        printf 'file-named-2=absent\n'
      fi
    )
    ;;
  stderr-pipe)
    # Christiansen section 1d: send only stderr through a pipe, leave stdout alone.
    exec 3>&1
    {
      emit
    } 2>&1 1>&3 3>&- | tr '[:lower:]' '[:upper:]' >"$d/piped"
    exec 3>&-
    got_piped=$(cat "$d/piped")
    printf 'piped=<%s>\n' "$got_piped"
    ;;
  short-circuit)
    # POSIX XCU 2.9.3: && does not evaluate its right side when the left side fails.
    # Under set -u, evaluating "$X" while X is unset would abort the shell; csh aborts here.
    unset X
    set -u
    if [ -n "${X+set}" ] && [ "$X" = foo ]; then
      printf 'guard=taken\n'
    else
      printf 'guard=skipped\n'
    fi
    printf 'default=%s\n' "${X-fallback}"
    ;;
  compound-pipe)
    # Control structures are commands, so they sit in pipelines and conditions.
    for i in c a b; do printf '%s\n' "$i"; done | sort | while read -r l; do printf 'got:%s\n' "$l"; done
    if printf 'x\n' | grep -q x; then
      printf 'pipe-condition=true\n'
    fi
    ;;
  function)
    # Functions have their own positional parameters and a return status; csh has aliases only.
    greet() {
      printf 'hello %s (%s args)\n' "$1" "$#"
      return 3
    }
    greet world extra
    rc=$?
    printf 'status=%s\n' "$rc"
    ;;
  trap)
    # Any signal and the EXIT pseudo-signal can be trapped; csh has only onintr for SIGINT.
    trap 'printf "handler=TERM\n"' TERM
    trap 'printf "handler=USR1\n"' USR1
    trap 'printf "handler=EXIT\n"; rm -rf "$d"' EXIT
    kill -s TERM $$
    kill -s USR1 $$
    ;;
  quoting)
    v='Bill asked, "How'\''s tricks?"'
    q="cost is \$5 and \"quoted\""
    m='line1
line2'
    b="hello!"
    multi=no
    case $m in
      *"$nl"*) multi=yes ;;
      *) ;;
    esac
    printf 'single=<%s>\n' "$v"
    printf 'escaped-dollar=<%s>\n' "$q"
    printf 'multiline=%s\n' "$multi"
    printf 'bang=<%s>\n' "$b"
    ;;
  heredoc)
    v=X
    quoted=$(
      cat <<'EOF'
v=$v
EOF
    )
    unquoted=$(
      cat <<EOF
v=$v
EOF
    )
    inner=$(
      cat <<'EOF'
a
'EOF'
b
EOF
    )
    expect="a${nl}'EOF'${nl}b"
    kept=no
    if [ "$inner" = "$expect" ]; then
      kept=yes
    fi
    printf 'quoted-delimiter=<%s>\n' "$quoted"
    printf 'unquoted-delimiter=<%s>\n' "$unquoted"
    printf 'quoted-terminator-line-is-body=%s\n' "$kept"
    ;;
  noclobber)
    set -C
    refused=no
    : >"$d/f"
    if (echo b >"$d/f") 2>/dev/null; then
      refused=no
    else
      refused=yes
    fi
    first=$(cat "$d/f")
    echo c >|"$d/f"
    printf 'second-write-refused=%s\n' "$refused"
    printf 'content-after-refusal=<%s>\n' "$first"
    final=$(cat "$d/f")
    printf 'content-after-override=<%s>\n' "$final"
    ;;
  *)
    printf 'usage: %s MODE\n' "$0" >&2
    exit 2
    ;;
esac
