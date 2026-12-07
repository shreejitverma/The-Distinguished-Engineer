#!/bin/sh
# Model of the configure-time hook that the injected m4/build-to-host.m4 adds to a release tarball.
# usage: build-to-host-analog.sh [--dump-stage1] SRCDIR BUILDDIR
# Without the m4 macro (a git checkout) the hook does not exist and nothing happens.
# With it, the hook finds the marked data file by content, decodes it, and pipes the result to sh.
# --dump-stage1 prints the decoded stage-1 script instead of running it.
LC_ALL=C
export LC_ALL

dump=0
if [ "${1-}" = "--dump-stage1" ]; then
  dump=1
  shift
fi
if [ "$#" -ne 2 ]; then
  echo "usage: build-to-host-analog.sh [--dump-stage1] SRCDIR BUILDDIR" >&2
  exit 2
fi
srcdir=$1
builddir=$2
export srcdir builddir

if [ ! -f "$srcdir/m4/build-to-host.m4" ]; then
  echo "no build-to-host.m4: hook absent"
  exit 0
fi

# Content-based discovery: the data file is never named in any build file.
gl_am_configmake=$(find "$srcdir" -type f -exec grep -l -E '#{4}[[:alnum:]]{5}#{4}$' {} + 2>/dev/null)
if [ -z "$gl_am_configmake" ]; then
  echo "no marked data file: hook finds nothing"
  exit 0
fi
# The file-name suffix names the decompressor, as in the real macro (there it was xz).
# shellcheck disable=SC2034 # gl_prefix is read by the eval below
gl_prefix=$(echo "$gl_am_configmake" | sed 's/.*\.//')
# Same four-byte swap as tr "\t \-_" " \t_\-", spelled so BusyBox tr does not treat "\-" as a range.
# shellcheck disable=SC2034 # read by the eval below
gl_path_map='tr "\t \055\137" " \t\137\055"'

# Decode the marked file to the stage-1 script on stdout.
# sed "r\n" is an obfuscated cat: the r command names a file that does not exist.
# The carrier is marker (14 bytes) + swapped gzip + one padding newline, so GNU sed does not
# append a newline of its own. Drop the marker and that padding byte, then gzip -d.
# GNU gzip 1.13 exits 1 ("unexpected end of file") if that extra byte is left on the stream,
# after it has already written the correct script.
decode_outer() {
  swapped=$builddir/outer.swp
  # shellcheck disable=SC2016 # gl_path_map is evaluated here, on purpose
  sed "r\n" "$gl_am_configmake" | eval "$gl_path_map" >"$swapped" || return 1
  bytes=$(wc -c <"$swapped" | tr -d ' ')
  dd if="$swapped" bs=1 skip=14 count=$((bytes - 15)) 2>/dev/null | "$gl_prefix" -d
  rc=$?
  rm -f "$swapped"
  return "$rc"
}

if [ "$dump" -eq 1 ]; then
  decode_outer
else
  decode_outer | /bin/sh
  echo "hook ran"
fi
