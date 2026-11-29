#!/bin/sh
# probe: print the build identity a shell reports about itself, one "key=value" line each.
# For bash these are the strings configure bakes in (bash-5.3 Makefile.in SYSTEM_FLAGS passes
# CONF_HOSTTYPE, CONF_OSTYPE and CONF_MACHTYPE to version.c), plus the special built-ins that
# mkbuiltins marks. Other shells print n/a values.
printf 'bash_version=%s\n' "${BASH_VERSION-}"
if [ -n "${BASH_VERSION-}" ]; then
  # bash-only syntax and variables go through eval so that other shells never parse them
  eval '
    printf "version_major=%s\n" "${BASH_VERSINFO[0]}"
    printf "release_status=%s\n" "${BASH_VERSINFO[4]}"
    case $MACHTYPE in
      "$HOSTTYPE"-*-"$OSTYPE") printf "machtype_consistent=yes\n" ;;
      *) printf "machtype_consistent=no\n" ;;
    esac
    printf "special_builtins="
    enable -s | while read -r _ name; do printf "%s\n" "$name"; done | LC_ALL=C sort | tr "\n" " "
    printf "\n"
  '
else
  printf 'version_major=n/a\nrelease_status=n/a\nmachtype_consistent=n/a\nspecial_builtins=n/a\n'
fi
# A special built-in's prefix assignment persists in Posix mode (POSIX.1-2024 XCU 2.15); report it.
v=1 :
printf 'special_prefix_assignment=%s\n' "${v-unset}"
