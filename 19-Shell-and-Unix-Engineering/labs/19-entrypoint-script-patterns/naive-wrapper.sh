#!/bin/sh
# naive-wrapper.sh CMD [ARG...]: the common mistake. It runs CMD as a child without exec and
# without a trap, so a signal sent to this shell never reaches CMD.
"$@"
exit "$?"
