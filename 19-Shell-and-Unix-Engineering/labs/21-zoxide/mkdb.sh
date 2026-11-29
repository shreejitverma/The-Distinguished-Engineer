#!/bin/sh
# mkdb.sh DATA_DIR [RANK_HEX AGE_SECONDS PATH]...
#
# Writes a zoxide "db.zo" in the legacy bincode layout that every released zoxide up to 0.10.0
# reads, and that the unreleased plain-text db.txt build still imports:
#   u32 LE version (3), u64 LE entry count,
#   then per entry: u64 LE path length, path bytes, f64 LE rank, u64 LE last_accessed.
# RANK_HEX is the 16 hex digits of the IEEE-754 double (3ff0000000000000 is 1.0, 4024000000000000 is 10.0).
# AGE_SECONDS is subtracted from the current time to give last_accessed.
# The file is the whole point of the lab: it lets a test pin an entry's age, which no zoxide command can do.
set -eu
LC_ALL=C
export LC_ALL

# le_hex HEXDIGITS: emit the bytes of a big-endian hex string in little-endian order.
le_hex() {
  _h=$1
  while [ -n "$_h" ]; do
    _pair=${_h#"${_h%??}"}
    _h=${_h%??}
    # shellcheck disable=SC2059 # the octal escape is built on purpose
    printf "\\$(printf '%03o' "$((0x$_pair))")"
  done
}

# le_num N BYTES: emit N as an unsigned little-endian integer of BYTES bytes.
le_num() {
  _n=$1
  _k=$2
  while [ "$_k" -gt 0 ]; do
    # shellcheck disable=SC2059 # the octal escape is built on purpose
    printf "\\$(printf '%03o' "$((_n % 256))")"
    _n=$((_n / 256))
    _k=$((_k - 1))
  done
}

[ "$#" -ge 1 ] || {
  echo "usage: mkdb.sh DATA_DIR [RANK_HEX AGE_SECONDS PATH]..." >&2
  exit 2
}
data_dir=$1
shift
[ $(($# % 3)) -eq 0 ] || {
  echo "mkdb.sh: arguments after DATA_DIR come in triples" >&2
  exit 2
}
mkdir -p "$data_dir"
now=$(date +%s)
count=$(($# / 3))
{
  le_num 3 4
  le_num "$count" 8
  while [ "$#" -gt 0 ]; do
    rank=$1
    age=$2
    path=$3
    shift 3
    le_num "${#path}" 8
    printf '%s' "$path"
    le_hex "$rank"
    le_num "$((now - age))" 8
  done
} >"$data_dir/db.zo"
