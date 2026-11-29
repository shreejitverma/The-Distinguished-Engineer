#!/bin/sh
# conffile-decision.sh: a MODEL of dpkg's conffile decision (deferred_configure_conffile and
# promptconfaction in dpkg src/main/configure.c, as read on 2026-11-28).
#
# Usage: conffile-decision.sh [--confnew] [--confold] [--confdef] [--confask] [--confmiss] OLD CUR NEW
#   OLD  hash of the conffile at the last install (or "newconffile" when the file is new to dpkg)
#   CUR  hash of the file on disk now (or "nonexistent")
#   NEW  hash of the file shipped in the new package
# Hashes are opaque words here; dpkg uses MD5.
# Prints one word:
#   identical         CUR equals NEW: nothing to ask, the .dpkg-new file is dropped
#   new-conffile      install the shipped file as a new conffile
#   keep              keep the file on disk, drop the shipped one
#   install           install the shipped file with no backup
#   keep+dpkg-dist    keep the file on disk, save the shipped file as .dpkg-dist
#   install+dpkg-old  install the shipped file, save the file on disk as .dpkg-old
#   prompt-keep       a human would be asked; Enter chooses keep
set -eu

confnew=0 confold=0 confdef=0 confask=0 confmiss=0
while [ "$#" -gt 0 ]; do
  case $1 in
    --confnew) confnew=1 ;;
    --confold) confold=1 ;;
    --confdef) confdef=1 ;;
    --confask) confask=1 ;;
    --confmiss) confmiss=1 ;;
    --) shift && break ;;
    *) break ;;
  esac
  shift
done
[ "$#" -eq 3 ] || {
  echo "usage: conffile-decision.sh [--conf*] OLD CUR NEW" >&2
  exit 2
}
old=$1
cur=$2
new=$3

# Step 1: the default action, from the 2x2 table conffoptcells[useredited][distedited].
prompt=0
if [ "$cur" = "$new" ]; then
  echo identical
  exit 0
elif [ "$cur" = nonexistent ] && [ "$confmiss" -eq 1 ]; then
  echo new-conffile
  exit 0
elif [ "$old" = newconffile ]; then
  if [ "$cur" = nonexistent ]; then
    echo new-conffile
    exit 0
  fi
  prompt=1 # a local file and a shipped file, both new to dpkg: always a prompt, default keep
  default=keep
else
  useredited=0 distedited=0
  [ "$old" = "$cur" ] || useredited=1
  [ "$old" = "$new" ] || distedited=1
  if [ "$confask" -eq 1 ] && [ "$useredited" -eq 1 ]; then
    prompt=1
    default=keep
  elif [ "$useredited" -eq 0 ] && [ "$distedited" -eq 0 ]; then
    default=keep
  elif [ "$useredited" -eq 0 ] && [ "$distedited" -eq 1 ]; then
    default=install
  elif [ "$useredited" -eq 1 ] && [ "$distedited" -eq 0 ]; then
    default=keep
  else
    prompt=1
    default=keep
  fi
fi

# Step 2: only a prompt is influenced by the --force-conf* options, and an answer taken at a
# prompt (or forced in its place) always leaves a backup.
if [ "$prompt" -eq 0 ]; then
  echo "$default"
  exit 0
fi
if [ "$confdef" -eq 0 ] && [ "$confnew" -eq 1 ]; then
  echo install+dpkg-old
elif [ "$confdef" -eq 0 ] && [ "$confold" -eq 1 ]; then
  echo keep+dpkg-dist
elif [ "$confdef" -eq 1 ]; then
  # --force-confdef takes the default action; a default always exists in this model.
  case $default in
    keep) echo keep+dpkg-dist ;;
    *) echo install+dpkg-old ;;
  esac
else
  echo prompt-keep
fi
