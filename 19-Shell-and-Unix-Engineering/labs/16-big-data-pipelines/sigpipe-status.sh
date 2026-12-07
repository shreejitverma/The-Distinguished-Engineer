#!/bin/sh
# sigpipe-status.sh WORKDIR: stop a big producer early and report what the shell saw.
# dd would write 100 MiB; head -c 10 exits after the first read, so dd dies of SIGPIPE on its next write.
# Prints "status=N" (pipeline status, with pipefail when the shell has it) and "pipefail=yes|no",
# then "producer=killed" when dd never reported finishing its 102400 blocks, "producer=finished" otherwise.
set -u

dir=$(mktemp -d "$1/sigpipe.XXXXXX")
pipefail=no
# shellcheck disable=SC3040 # probing the shell for pipefail is the point of this script
if (set -o pipefail) 2>/dev/null; then
  # shellcheck disable=SC3040 # reached only when the probe above succeeded
  set -o pipefail
  pipefail=yes
fi

# Replace the producer subshell with dd so pipefail sees the actual signal death.
(exec dd if=/dev/zero bs=1024 count=102400 2>"$dir/dd.err") | head -c 10 >/dev/null
echo "status=$?"
echo "pipefail=$pipefail"
if grep -q '^102400+0 records out' "$dir/dd.err"; then
  echo "producer=finished"
else
  echo "producer=killed"
fi
rm -rf "$dir"
