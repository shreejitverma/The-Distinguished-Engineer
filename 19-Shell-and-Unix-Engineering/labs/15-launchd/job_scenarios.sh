#!/bin/sh
# job_scenarios.sh MODE DIR [SECONDS]
# Programs a launchd job runs in the lab; each one records what it did under DIR.
#   orphan   DIR       start a background /bin/sleep 300, record its pid in DIR/child.pid, exit 0
#   runlog   DIR SECS  append "start EPOCH PID" to DIR/runs.log, sleep SECS, append "end EPOCH PID"
#   exitnow  DIR       append "start EPOCH PID" to DIR/runs.log and exit 1 at once
#   stubborn DIR       ignore SIGTERM, record "start EPOCH PID" in DIR/runs.log, loop until SIGKILL
mode=${1:-}
dir=${2:-}
if [ ! -d "$dir" ]; then
  echo 'usage: job_scenarios.sh MODE DIR [SECONDS]' >&2
  exit 2
fi

# stamp WORD: append "WORD EPOCH PID" to DIR/runs.log, PID being this script's.
stamp() {
  t=$(date +%s)
  printf '%s %s %s\n' "$1" "$t" "$$" >>"$dir/runs.log"
}

case $mode in
  orphan)
    /bin/sleep 300 &
    echo "$!" >"$dir/child.pid"
    ;;
  runlog)
    stamp start
    /bin/sleep "${3:?SECONDS}"
    stamp end
    ;;
  exitnow)
    stamp start
    exit 1
    ;;
  stubborn)
    trap '' TERM
    stamp start
    while :; do /bin/sleep 1; done
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
