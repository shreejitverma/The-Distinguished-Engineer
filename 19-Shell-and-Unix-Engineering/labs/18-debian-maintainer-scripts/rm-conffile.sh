#!/bin/sh
# rm-conffile.sh: a simplified MODEL of "dpkg-maintscript-helper rm_conffile" (dpkg
# src/dpkg-maintscript-helper.sh, rm_conffile, prepare_rm_conffile, finish_rm_conffile,
# abort_rm_conffile, as read on 2026-11-28).
# Differences: versions are plain integers, and ORIG_SUM stands in for the conffile hash that the
# real helper reads with dpkg-query.
#
# Usage (environment: DPKG_ROOT, DPKG_MAINTSCRIPT_NAME, ORIG_SUM):
#   rm-conffile.sh CONFFILE LASTVERSION -- ACTION [OLDVERSION]
set -eu

conf=$1
last=$2
shift 3
action=$1
oldv=${2-}
root=${DPKG_ROOT-}
file=$root$conf

case $DPKG_MAINTSCRIPT_NAME in
  preinst)
    case $action in
      install | upgrade)
        if [ -n "$oldv" ] && [ "$oldv" -le "$last" ] && [ -e "$file" ]; then
          sum=$(cksum <"$file")
          if [ "$sum" != "$ORIG_SUM" ]; then
            mv -f "$file" "$file.dpkg-backup"
          else
            mv -f "$file" "$file.dpkg-remove"
          fi
        fi
        ;;
      *) ;;
    esac
    ;;
  postinst)
    if [ "$action" = configure ] && [ -n "$oldv" ] && [ "$oldv" -le "$last" ]; then
      if [ -e "$file.dpkg-backup" ]; then
        echo "Obsolete conffile $file has been modified locally."
        mv -f "$file.dpkg-backup" "$file.dpkg-bak"
      fi
      if [ -e "$file.dpkg-remove" ]; then
        echo "Removing obsolete conffile $file ..."
        rm -f "$file.dpkg-remove"
      fi
    fi
    ;;
  postrm)
    if [ "$action" = purge ]; then
      rm -f "$file.dpkg-bak" "$file.dpkg-remove" "$file.dpkg-backup"
    fi
    case $action in
      abort-install | abort-upgrade)
        if [ -n "$oldv" ] && [ "$oldv" -le "$last" ]; then
          if [ -e "$file.dpkg-remove" ]; then mv "$file.dpkg-remove" "$file"; fi
          if [ -e "$file.dpkg-backup" ]; then mv "$file.dpkg-backup" "$file"; fi
        fi
        ;;
      *) ;;
    esac
    ;;
  *) ;;
esac
