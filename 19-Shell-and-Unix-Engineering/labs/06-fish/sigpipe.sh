#!/bin/sh
# sigpipe: does a shell function keep running after the reader of its pipe has exited?
# Usage: sigpipe.sh FLAGFILE
# The function writes "first", waits one second in an external sleep, writes "second", then creates FLAGFILE.
# head exits after the first line, so the second write meets a pipe with no reader and SIGPIPE ends the writer.
# Prints "killed" if FLAGFILE was never created and "survived" if it was.
flag=$1
producer() {
  echo first
  /bin/sleep 1
  echo second
  : >"$flag"
}
# shellcheck disable=SC2312 # the producer dying of SIGPIPE is the behavior under test, observed through FLAGFILE
producer | head -n 1 >/dev/null
if [ -e "$flag" ]; then
  echo survived
else
  echo killed
fi
