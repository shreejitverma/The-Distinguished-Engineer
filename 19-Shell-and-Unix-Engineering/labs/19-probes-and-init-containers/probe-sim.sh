#!/bin/sh
# probe-sim: model of the kubelet probe worker's threshold logic for one container.
# A port of recordResult (pkg/kubelet/prober/probe_result.go) and of the hold rule in doProbe
# (pkg/kubelet/prober/worker.go), read on 2026-11-29. It models the sequence of results only, not time.
# Usage: probe-sim.sh KIND SUCCESS_THRESHOLD FAILURE_THRESHOLD RESULTS
#   KIND is liveness, readiness, or startup; RESULTS uses S (success), F (failure), and E (error).
set -u

if [ "$#" -ne 4 ]; then
  echo "usage: probe-sim.sh KIND SUCCESS_THRESHOLD FAILURE_THRESHOLD RESULTS" >&2
  exit 2
fi
kind=$1
success_threshold=$2
failure_threshold=$3
results=$4

# The value a worker publishes before its first committed result (worker.go, newWorker).
case $kind in
  readiness) published=failure ;;
  liveness) published=success ;;
  startup) published=unknown ;;
  *)
    echo "probe-sim: unknown kind: $kind" >&2
    exit 2
    ;;
esac
case $results in
  *[!SFE]*)
    echo "probe-sim: results must contain only S, F, or E" >&2
    exit 2
    ;;
  *) ;;
esac
printf 'kind=%s success_threshold=%s failure_threshold=%s initial=%s\n' \
  "$kind" "$success_threshold" "$failure_threshold" "$published"

last=''
run=0
step=0
held=no
last_commit=none
while [ -n "$results" ]; do
  letter=${results%"${results#?}"}
  results=${results#?}
  step=$((step + 1))
  if [ "$held" = yes ]; then
    printf '%d %s held\n' "$step" "$letter"
    continue
  fi
  case $letter in
    S) need=$success_threshold value=success ;;
    F) need=$failure_threshold value=failure ;;
    *)
      # doProbe discards an error before recordResult sees it.
      printf '%d %s discarded\n' "$step" "$letter"
      continue
      ;;
  esac
  if [ "$letter" = "$last" ]; then
    run=$((run + 1))
  else
    last=$letter
    run=1
  fi
  if [ "$run" -lt "$need" ]; then
    printf '%d %s run=%d below-threshold\n' "$step" "$letter" "$run"
    continue
  fi
  published=$value
  last_commit=$step
  printf '%d %s run=%d committed=%s\n' "$step" "$letter" "$run" "$published"
  # A failed liveness probe and any committed startup result stop the worker until a new container appears.
  if { [ "$kind" = liveness ] && [ "$value" = failure ]; } || [ "$kind" = startup ]; then
    held=yes
  fi
done
printf 'published=%s held=%s last_commit=%s\n' "$published" "$held" "$last_commit"
