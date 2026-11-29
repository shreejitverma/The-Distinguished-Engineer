#!/bin/sh
# bg-stdin.sh VARIANT: start /bin/cat as an asynchronous job and wait for it. Run it with a
# regular file on stdin and see whether the job inherits it (cat then prints it) or gets
# /dev/null (POSIX.1-2024 XCU 2.9.3.1, job control disabled).
#   plain  /bin/cat &
#   dup    /bin/cat <&0 &
#   fd3    exec 3<&0; /bin/cat <&3 3<&- &   (saves stdin first, so no shell can replace it)
case $1 in
  plain) /bin/cat & ;;
  dup) /bin/cat <&0 & ;;
  fd3)
    exec 3<&0
    /bin/cat <&3 3<&- &
    ;;
  *)
    echo "usage: bg-stdin.sh plain|dup|fd3" >&2
    exit 64
    ;;
esac
wait
