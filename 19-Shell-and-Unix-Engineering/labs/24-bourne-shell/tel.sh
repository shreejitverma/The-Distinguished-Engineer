#!/bin/sh
# tel: the "shell procedure" from Bourne, "The UNIX Shell", BSTJ 57(6), 1978, section III.
# Adapted: the paper reads /usr/lib/telnos; this copy reads the file named by $TELNOS.
# Usage: TELNOS=file tel.sh NAME...
# Prints the lines of $TELNOS that contain each NAME, one NAME at a time, in argument order.
for i; do
  grep "$i" <"$TELNOS"
done
