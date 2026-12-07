#!/bin/sh
# path_helper_sim.sh [-c | -s]: run the path_helper model in path_helper_lib.sh as a command.
# Reads PATH, MANPATH, SHELL and PATH_HELPER_ROOT from the environment, like the real tool.
case $0 in
  */*) here=${0%/*} ;;
  *) here=. ;;
esac
# shellcheck source=SCRIPTDIR/path_helper_lib.sh
. "$here/path_helper_lib.sh"
path_helper_main "$@"
