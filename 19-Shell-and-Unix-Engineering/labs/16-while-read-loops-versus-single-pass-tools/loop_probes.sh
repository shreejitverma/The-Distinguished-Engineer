#!/bin/sh
# loop_probes.sh: the same job done by a while-read loop and by a single-pass tool.
# Usage: loop_probes.sh MODE [FILE]
# External commands (tr, cut, awk, mytool) are looked up through PATH so a test can count their runs.
mode=${1:?usage: loop_probes.sh MODE [FILE]}
file=${2-}

case $mode in
  upper-loop)
    # One fork+exec of tr per input line.
    while IFS= read -r line; do
      printf '%s\n' "$line" | tr '[:lower:]' '[:upper:]'
    done <"$file"
    ;;
  upper-pass)
    # One fork+exec of tr for the whole file.
    tr '[:lower:]' '[:upper:]' <"$file"
    ;;
  key-loop)
    # Builtins only: read splits on IFS, printf is a builtin; no process is created per line.
    while IFS=: read -r key _; do
      printf '%s\n' "$key"
    done <"$file"
    ;;
  key-cut)
    cut -d: -f1 <"$file"
    ;;
  sum-loop)
    sum=0
    while IFS=: read -r _ _ val; do
      sum=$((sum + val))
    done <"$file"
    printf '%d\n' "$sum"
    ;;
  sum-awk)
    awk -F: '{ s += $3 } END { print s + 0 }' <"$file"
    ;;
  count-pipe)
    # The loop is the last stage of a pipeline: whether n survives depends on the shell.
    # shellcheck disable=SC2002 # the pipeline is the point
    # shellcheck disable=SC2030 # n is set inside the pipeline stage on purpose
    # Counters start at 0: posh 0.14.1 aborts on $((n + 1)) when n is unset.
    n=0
    cat "$file" | while IFS= read -r _; do
      n=$((n + 1))
    done
    # shellcheck disable=SC2031 # n is set in the loop; whether it is visible here is what the probe reports
    printf '%d\n' "${n:-0}"
    ;;
  count-redirect)
    # The loop reads a redirection, so it runs in the current shell in every shell.
    r=0
    while IFS= read -r _; do
      r=$((r + 1))
    done <"$file"
    printf '%d\n' "${r:-0}"
    ;;
  count-group)
    # The group is the last stage and holds the loop, so the counter is read inside the same stage.
    # shellcheck disable=SC2002 # the pipeline is the point
    cat "$file" | {
      g=0
      while IFS= read -r _; do
        g=$((g + 1))
      done
      printf '%d\n' "${g:-0}"
    }
    ;;
  handoff-file)
    # After one read from a regular file, the next process sees the rest of the file.
    {
      IFS= read -r first
      rest=$(/bin/cat | awk '{ n += length($0) + 1 } END { print n + 0 }')
      printf 'first=%s rest=%s\n' "$first" "$rest"
    } <"$file"
    ;;
  handoff-pipe)
    # After one read from a pipe, the next process sees the rest of the pipe: read took no extra byte.
    /bin/cat "$file" | {
      IFS= read -r first
      rest=$(/bin/cat | awk '{ n += length($0) + 1 } END { print n + 0 }')
      printf 'first=%s rest=%s\n' "$first" "$rest"
    }
    ;;
  steal)
    # A command in the loop body that reads stdin eats the rest of the loop's input.
    n=0
    while IFS= read -r _; do
      n=$((n + 1))
      /bin/cat >/dev/null
    done <"$file"
    printf '%d\n' "$n"
    ;;
  steal-guarded)
    n=0
    while IFS= read -r _; do
      n=$((n + 1))
      /bin/cat >/dev/null </dev/null
    done <"$file"
    printf '%d\n' "$n"
    ;;
  steal-fd3)
    # The loop reads descriptor 3, so a body command that reads stdin cannot touch the loop input.
    n=0
    while IFS= read -r _ <&3; do
      n=$((n + 1))
      /bin/cat >/dev/null
    done 3<"$file"
    printf '%d\n' "$n"
    ;;
  lastline-plain)
    # The final line has no newline: read returns 1 with the data in the variable.
    n=0
    while IFS= read -r _; do
      n=$((n + 1))
    done <"$file"
    printf '%d\n' "$n"
    ;;
  lastline-fixed)
    n=0
    while IFS= read -r line || [ -n "$line" ]; do
      n=$((n + 1))
    done <"$file"
    printf '%d\n' "$n"
    ;;
  mangle-plain)
    # shellcheck disable=SC2162 # the missing -r and IFS= is what the probe shows
    read line <"$file"
    printf '[%s]\n' "$line"
    ;;
  mangle-raw)
    IFS= read -r line <"$file"
    printf '[%s]\n' "$line"
    ;;
  tool-loop)
    # One mytool per input line.
    while IFS= read -r line; do
      mytool "$line"
    done <"$file"
    ;;
  tool-xargs)
    # mytool once for all arguments (xargs batches within ARG_MAX).
    xargs mytool <"$file"
    ;;
  tool-xargs-n2)
    xargs -n 2 mytool <"$file"
    ;;
  *)
    printf 'loop_probes: unknown mode: %s\n' "$mode" >&2
    exit 64
    ;;
esac
