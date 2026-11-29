#!/bin/sh
# fixture.sh DIR: build the fixed file tree the glob-qualifier tests expand patterns in.
# DIR must already exist and be empty.
# Every size, mode, and time is set explicitly so each expected list is deterministic.
#
#   k0 k1 k1024 k1025         regular files of 0, 1, 1024, and 1025 bytes
#   m1 m2 m3                  modification times 2020, 2021, 2022 (oldest first)
#   fresh                     modification time now
#   run.sh                    mode 755; priv mode 600; ww mode 666; odd004 mode 004
#   full/x  empty  nested/inner/deep.txt   directories
#   lnk -> k1, big -> k1025, dangling -> nowhere, dlink -> full   symbolic links
#   fifo                      a named pipe
#   a2 a9 a10                 names that sort differently by number than by character
#   ".dot" and "sp ace"       a hidden file and a name with a blank
set -eu
umask 022
[ "$#" -eq 1 ] || {
  echo "usage: fixture.sh DIR" >&2
  exit 2
}
cd "$1"
: >k0
printf 'a' >k1
head -c 1024 /dev/zero >k1024
head -c 1025 /dev/zero >k1025
: >m1
: >m2
: >m3
touch -t 202001010000 m1
touch -t 202101010000 m2
touch -t 202201010000 m3
: >fresh
: >run.sh
chmod 755 run.sh
: >priv
chmod 600 priv
: >ww
chmod 666 ww
: >odd004
chmod 004 odd004
: >a2
: >a9
: >a10
: >.dot
: >"sp ace"
mkdir full empty nested
: >full/x
mkdir nested/inner
: >nested/inner/deep.txt
ln -s k1 lnk
ln -s nowhere dangling
ln -s full dlink
mkfifo fifo
ln -s k1025 big
