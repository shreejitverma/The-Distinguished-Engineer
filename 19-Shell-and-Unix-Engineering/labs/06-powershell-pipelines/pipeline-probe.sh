#!/bin/sh
# pipeline-probe: the byte-stream side of the contrast with PowerShell's object pipeline.
# Usage: pipeline-probe.sh stream DIR      a stage reads record 1 before the producer writes record 2
#        pipeline-probe.sh blocking DIR    the same harness with sort in the middle: sort emits only at EOF
#        pipeline-probe.sh records DIR     a newline in a file name splits a text record, NUL does not
#        pipeline-probe.sh bytes           a pipe transports arbitrary bytes unchanged
#        pipeline-probe.sh status          pipeline status is the last stage; pipefail where it exists
#        pipeline-probe.sh lastpipe        whether the last stage's assignment survives in the parent
#        pipeline-probe.sh early           a consumer that stops early stops the producer (SIGPIPE)
# DIR must be an existing, empty scratch directory owned by the caller; the probe only creates files in it.

mode=${1:?mode}

# produce DIR TENTHS: write one line, wait up to TENTHS tenths of a second for DIR/seen, then write a
# second line, and record in DIR/verdict whether the consumer had read line one in time.
produce() {
  printf 'first\n'
  n=0
  while [ ! -e "$1/seen" ] && [ "$n" -lt "$2" ]; do
    /bin/sleep 0.1
    n=$((n + 1))
  done
  if [ -e "$1/seen" ]; then
    echo early >"$1/verdict"
  else
    echo blocked >"$1/verdict"
  fi
  printf 'second\n'
}

# consume DIR: read one line, announce it by creating DIR/seen, then drain the rest.
consume() {
  read -r a
  : >"$1/seen"
  cat >/dev/null
  printf '%s\n' "$a"
}

case $mode in
  stream)
    # Waits up to 10 s for the consumer; a pipeline that buffered its whole input would time out.
    dir=${2:?dir}
    got=$(produce "$dir" 100 | consume "$dir")
    verdict=$(cat "$dir/verdict")
    printf 'first_read=%s verdict=%s\n' "$got" "$verdict"
    ;;
  blocking)
    # sort cannot emit before EOF, so the consumer never sees line one while the producer waits.
    dir=${2:?dir}
    got=$(produce "$dir" 30 | sort | consume "$dir")
    verdict=$(cat "$dir/verdict")
    printf 'first_read=%s verdict=%s\n' "$got" "$verdict"
    ;;
  records)
    dir=${2:?dir}
    name=$(printf 'a\nb')
    : >"$dir/$name"
    lines=$(find "$dir" -type f -print | wc -l)
    nuls=$(find "$dir" -type f -print0 | tr -cd '\000' | wc -c)
    printf 'newline_records=%s nul_records=%s\n' "$((lines + 0))" "$((nuls + 0))"
    ;;
  bytes)
    # NUL, DEL-range bytes, CR LF and Ctrl-Z must all pass through two external stages intact.
    printf '\000\377\200\r\n\032' | cat | cat | od -An -v -tx1 | tr -d ' \n'
    printf '\n'
    ;;
  status)
    false | true
    s1=$?
    true | false
    s2=$?
    ! false | true
    s3=$?
    # shellcheck disable=SC3040 # pipefail is probed on purpose: some shells have no such option
    if (set -o pipefail) >/dev/null 2>&1; then
      pf=$(
        # shellcheck disable=SC3040 # reached only where the probe above succeeded
        set -o pipefail
        false | true
        echo $?
      )
    else
      pf=unsupported
    fi
    printf 'last_ok=%s last_fail=%s negated=%s pipefail=%s\n' "$s1" "$s2" "$s3" "$pf"
    ;;
  lastpipe)
    # The assignment sits in an eval string so that no formatter or linter can reshape the pipeline.
    eval 'x=parent; printf "child\n" | { read -r x; }; printf "x=%s\n" "$x"'
    ;;
  early)
    # yes writes forever; head -n 3 exits after three lines; yes must then die of SIGPIPE or EPIPE.
    # yes's stderr is discarded: ksh93u+m connects stages with sockets, so yes reports ECONNRESET there.
    yes 2>/dev/null | head -n 3 | tr -d '\n'
    printf '\n'
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
