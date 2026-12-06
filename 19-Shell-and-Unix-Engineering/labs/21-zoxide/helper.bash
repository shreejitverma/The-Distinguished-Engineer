# shellcheck shell=bash
# Shared setup for the zoxide lab: an isolated HOME, data directory and directory tree per test.

# zo_setup: export a clean zoxide environment rooted in the test's temporary directory.
zo_setup() {
  command -v zoxide >/dev/null 2>&1 || {
    echo "zoxide is not installed; the lab needs it on PATH" >&2
    return 1
  }
  LAB_DIR=$BATS_TEST_DIRNAME
  export LAB_DIR
  LAB_ROOT=$BATS_TEST_TMPDIR/tree
  HOME=$BATS_TEST_TMPDIR/home
  _ZO_DATA_DIR=$BATS_TEST_TMPDIR/data
  export LAB_ROOT HOME _ZO_DATA_DIR
  unset _ZO_ECHO _ZO_EXCLUDE_DIRS _ZO_FZF_OPTS _ZO_MAXAGE _ZO_RESOLVE_SYMLINKS _ZO_DOCTOR
  mkdir -p "$LAB_ROOT" "$HOME" "$_ZO_DATA_DIR"
}

# zo_version: the zoxide version number, for example 0.10.0.
zo_version() {
  local out
  out=$(zoxide --version) || return 1
  printf '%s\n' "${out##* }"
}

# zo_at_least X.Y.Z: succeed when the installed zoxide is version X.Y.Z or newer.
zo_at_least() {
  local have want i
  have=$(zo_version) || return 1
  IFS=. read -r -a have <<<"$have"
  IFS=. read -r -a want <<<"$1"
  for i in 0 1 2; do
    if [ "${have[i]:-0}" -ne "${want[i]:-0}" ]; then
      [ "${have[i]:-0}" -gt "${want[i]:-0}" ]
      return
    fi
  done
  return 0
}

# zo_dbfile: the database file zoxide keeps in the data directory (db.zo up to 0.10.0, db.txt after).
zo_dbfile() {
  local f
  for f in db.txt db.zo; do
    if [ -f "$_ZO_DATA_DIR/$f" ]; then
      printf '%s\n' "$_ZO_DATA_DIR/$f"
      return 0
    fi
  done
  return 1
}

# zo_inode FILE: print the inode number of FILE.
zo_inode() {
  # shellcheck disable=SC2012,SC2312 # find has no POSIX way to print an inode number
  ls -i "$1" | awk '{ print $1 }'
}
