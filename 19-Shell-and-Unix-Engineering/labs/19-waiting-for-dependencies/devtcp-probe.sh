#!/bin/sh
# devtcp-probe.sh HOST PORT - one TCP connect through the /dev/tcp/HOST/PORT redirection.
# Exit 0 when the connect succeeded; non-zero when it failed or the shell does not implement /dev/tcp.
# The subshell contains the redirection error, which a special built-in would turn into a shell exit.
# shellcheck disable=SC3025 # /dev/tcp is the subject of this probe; POSIX leaves it undefined
(true >"/dev/tcp/$1/$2") 2>/dev/null
