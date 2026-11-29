#!/bin/sh
# child.sh READY TERM: a service that records its pid in READY once its TERM trap is installed,
# records TERM in the file TERM and exits 42 when terminated, and gives up after 20 seconds.
ready=$1
termfile=$2
trap 'echo TERM >"$termfile"; exit 42' TERM
echo "$$" >"$ready"
i=0
while [ "$i" -lt 20 ]; do
  /bin/sleep 1
  i=$((i + 1))
done
exit 0
