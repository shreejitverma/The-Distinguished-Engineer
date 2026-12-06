#!/usr/bin/env bats
# zoxide database mechanics: matching, frecency, aging, lazy pruning, exclusion, atomic writes.
# Every zoxide call goes through run_lab_c so the matrix can swap the shell that runs it.
# Ages are pinned by mkdb.sh, which writes a database with chosen ranks and timestamps.

# shellcheck disable=SC2016,SC2312,SC2030,SC2031 # code strings belong to the shell under test; bats runs each test in its own subshell

setup() {
  load ../lib/lab
  load helper
  zo_setup
  MKDB=$LAB_DIR/mkdb.sh
}

# Hex of the IEEE-754 doubles used as ranks.
R1=3ff0000000000000
R8=4020000000000000
R16=4030000000000000

@test "add starts a directory at score 1 and each repeat adds 1; a fresh entry is ranked x4" {
  mkdir -p "$LAB_ROOT/solo"
  run_lab_c 'zoxide add "$1" && zoxide add "$1" && zoxide add "$1" && zoxide query -l -s | sed "s/^ *//"' zo "$LAB_ROOT/solo"
  [ "$status" -eq 0 ]
  # rank 3, last access within the hour, so the query-time score is 3 * 4
  [ "$output" = "12.0 $LAB_ROOT/solo" ]
}

@test "recency multipliers: x4 within an hour, x2 within a day, x0.5 within a week, x0.25 after" {
  local d
  for d in h1 h2 d1 d2 w1 w2; do mkdir -p "$LAB_ROOT/$d"; done
  # Each age sits 100 s inside or outside a bucket edge (3600 s, 86400 s, 604800 s), and the ranks
  # are chosen so that all six query-time scores differ.
  run_lab_c '"$1" "$2" \
    "$4" 3500 "$3/h1" \
    "$4" 3700 "$3/h2" \
    "$5" 86300 "$3/d1" \
    "$4" 86500 "$3/d2" \
    "$5" 604700 "$3/w1" \
    "$5" 604900 "$3/w2" &&
    zoxide query -l -s -a | sed "s/^ *//"' zo "$MKDB" "$_ZO_DATA_DIR" "$LAB_ROOT" "$R16" "$R8"
  [ "$status" -eq 0 ]
  expected="64.0 $LAB_ROOT/h1
32.0 $LAB_ROOT/h2
16.0 $LAB_ROOT/d1
8.0 $LAB_ROOT/d2
4.0 $LAB_ROOT/w1
2.0 $LAB_ROOT/w2"
  [ "$output" = "$expected" ]
}

@test "keywords: case-insensitive, in order, last keyword must match the last path component" {
  local d
  mkdir -p "$LAB_ROOT/zxalpha/zxbeta" "$LAB_ROOT/zxbeta/zxalpha" "$LAB_ROOT/zxalphazxbeta"
  for d in zxalpha/zxbeta zxbeta/zxalpha zxalphazxbeta; do
    zoxide add "$LAB_ROOT/$d"
  done
  run_lab_c 'cd "$1" && shift && zoxide query -l -- "$@" | sed "s|^$PWD/||" | sort' zo "$LAB_ROOT" zxbeta
  # the last component rule: zxbeta/zxalpha has zxbeta only in a parent component
  [ "$output" = "zxalpha/zxbeta
zxalphazxbeta" ]
  run_lab_c 'cd "$1" && shift && zoxide query -l -- "$@" | sed "s|^$PWD/||" | sort' zo "$LAB_ROOT" zxal zxbe
  # in order: zxbeta/zxalpha has the two terms the wrong way round
  [ "$output" = "zxalpha/zxbeta
zxalphazxbeta" ]
  run_lab_c 'cd "$1" && shift && zoxide query -l -- "$@" | sed "s|^$PWD/||" | sort' zo "$LAB_ROOT" zxal / zxbe
  # a slash keyword forces a component boundary between the terms
  [ "$output" = "zxalpha/zxbeta" ]
  run_lab_c 'cd "$1" && shift && zoxide query -l -- "$@" | sed "s|^$PWD/||" | sort' zo "$LAB_ROOT" ZXALPHA/ZXBETA
  [ "$output" = "zxalpha/zxbeta" ]
}

@test "aging: when the total rank passes _ZO_MAXAGE every rank is scaled so the total is 90 percent of it" {
  mkdir -p "$LAB_ROOT/a" "$LAB_ROOT/b"
  export _ZO_MAXAGE=5
  # five adds reach the limit exactly (5 is not above 5); the sixth makes 6 and scales by 0.9 * 5 / 6;
  # the seventh makes 5.5 and scales by 0.9 * 5 / 5.5, which leaves 4.5 either way.
  run_lab_c 'i=0; while [ "$i" -lt 7 ]; do zoxide add "$1/a" || exit 1; i=$((i + 1)); done; zoxide query -l -s -a | sed "s/^ *//"' zo "$LAB_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "18.0 $LAB_ROOT/a" ]
}

@test "aging deletes any entry whose scaled rank falls below 1, including the directory just added" {
  mkdir -p "$LAB_ROOT/a" "$LAB_ROOT/b"
  export _ZO_MAXAGE=5
  run_lab_c 'i=0; while [ "$i" -lt 7 ]; do zoxide add "$1/a" || exit 1; i=$((i + 1)); done; zoxide add "$1/b" && zoxide query -l -s -a | sed "s/^ *//"' zo "$LAB_ROOT"
  [ "$status" -eq 0 ]
  # a: 4.5 * (0.9 * 5 / 5.5) * 4 = 14.7; b started at 1.0, was scaled to 0.82 and was removed in the same command
  [ "$output" = "14.7 $LAB_ROOT/a" ]
}

@test "a query hides a missing directory, -a shows it, and only entries unused for 90 days are pruned" {
  mkdir -p "$LAB_ROOT/real"
  # rank 1 everywhere; ages in days: gone-old 100, gone-recent 10, real 100
  run_lab_c '"$1" "$2" \
    "$3" 8640000 "$4/gone-old" \
    "$3" 864000 "$4/gone-recent" \
    "$3" 8640000 "$4/real" &&
    zoxide query -l -a | sed "s|^$4/||" | sort' zo "$MKDB" "$_ZO_DATA_DIR" "$R1" "$LAB_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "gone-old
gone-recent
real" ]
  # the default query checks the filesystem, hides both missing directories and prunes the old one
  run_lab_c 'zoxide query -l | sed "s|^$1/||"' zo "$LAB_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "real" ]
  run_lab_c 'zoxide query -l -a | sed "s|^$1/||" | sort' zo "$LAB_ROOT"
  [ "$output" = "gone-recent
real" ]
}

@test "add never records HOME (the default exclude list) and ignores a path matching _ZO_EXCLUDE_DIRS" {
  mkdir -p "$LAB_ROOT/keep" "$LAB_ROOT/skip-me"
  run_lab_c 'zoxide add "$HOME" && zoxide query -l -a | wc -l | tr -d " "'
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
  export _ZO_EXCLUDE_DIRS="$LAB_ROOT/skip-*"
  run_lab_c 'zoxide add "$1/skip-me" "$1/keep" && zoxide query -l -a | sed "s|^$1/||"' zo "$LAB_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "keep" ]
}

@test "a query deletes entries that match _ZO_EXCLUDE_DIRS from the database for good (zoxide 0.9.5 and later)" {
  mkdir -p "$LAB_ROOT/keep" "$LAB_ROOT/skip-me"
  run_lab_c '"$1" "$2" "$3" 100 "$4/keep" "$3" 100 "$4/skip-me" && zoxide query -l -a | sed "s|^$4/||" | sort' zo "$MKDB" "$_ZO_DATA_DIR" "$R1" "$LAB_ROOT"
  [ "$output" = "keep
skip-me" ]
  export _ZO_EXCLUDE_DIRS="$LAB_ROOT/skip-*"
  run_lab_c 'zoxide query -l -a | sed "s|^$1/||" | sort' zo "$LAB_ROOT"
  # 0.9.5 added "Lazily delete excluded directories from the database" (changelog); before it, the
  # exclude list only stopped add, and a query still listed an excluded entry (0.9.3 measured).
  if zo_at_least 0.9.5; then
    [ "$output" = "keep" ]
  else
    [ "$output" = "keep
skip-me" ]
  fi
  # the exclude list is gone again, yet the entry stays gone: the earlier query rewrote the database
  unset _ZO_EXCLUDE_DIRS
  run_lab_c 'zoxide query -l -a | sed "s|^$1/||" | sort' zo "$LAB_ROOT"
  if zo_at_least 0.9.5; then
    [ "$output" = "keep" ]
  else
    [ "$output" = "keep
skip-me" ]
  fi
}

@test "a path containing a newline is skipped silently so the one-entry-per-line output stays parseable" {
  nl=$(printf 'a\nb')
  mkdir -p "$LAB_ROOT/$nl"
  run_lab_c 'zoxide add "$1/$2" && zoxide query -l -a | wc -l | tr -d " "' zo "$LAB_ROOT" "$nl"
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
}

@test "add refuses a path that is not a directory" {
  : >"$LAB_ROOT/plain-file"
  run_lab_c 'zoxide add "$1/plain-file" 2>&1' zo "$LAB_ROOT"
  [ "$status" -ne 0 ]
  case $output in
    *"not a directory"*) ;;
    *) false ;;
  esac
}

@test "remove deletes an entry by absolute or by relative path and fails on an unknown path" {
  mkdir -p "$LAB_ROOT/one" "$LAB_ROOT/two"
  # the relative path is resolved against the physical working directory, so record physical paths
  run_lab_c 'root=$(cd "$1" && pwd -P) && zoxide add "$root/one" "$root/two" && zoxide remove "$root/one" && cd "$root" && zoxide remove two && zoxide query -l -a | wc -l | tr -d " "' zo "$LAB_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
  run_lab_c 'zoxide remove "$1/never-added" 2>&1' zo "$LAB_ROOT"
  [ "$status" -ne 0 ]
}

@test "a write replaces the database file through a rename: new inode, no temporary files left behind" {
  mkdir -p "$LAB_ROOT/w"
  run_lab_c 'zoxide add "$1/w"' zo "$LAB_ROOT"
  [ "$status" -eq 0 ]
  db=$(zo_dbfile)
  before=$(zo_inode "$db")
  run_lab_c 'zoxide add "$1/w"' zo "$LAB_ROOT"
  [ "$status" -eq 0 ]
  after=$(zo_inode "$db")
  [ "$before" != "$after" ]
  # exactly the database file remains: the tmp_XXXXXXXXXXXX file the write used was renamed over it
  [ "$(find "$_ZO_DATA_DIR" -type f | wc -l | tr -d ' ')" -eq 1 ]
}

@test "even a plain query rewrites the database (as of zoxide 0.10.0, which sorts and saves on every query)" {
  mkdir -p "$LAB_ROOT/q"
  run_lab_c 'zoxide add "$1/q"' zo "$LAB_ROOT"
  db=$(zo_dbfile)
  before=$(zo_inode "$db")
  run_lab_c 'zoxide query q' zo
  [ "$status" -eq 0 ]
  after=$(zo_inode "$db")
  [ "$before" != "$after" ]
}

@test "a corrupt database is a hard error and is left byte for byte as it was" {
  printf 'this is not a zoxide database\n' >"$_ZO_DATA_DIR/db.zo"
  cp "$_ZO_DATA_DIR/db.zo" "$BATS_TEST_TMPDIR/db.before"
  mkdir -p "$LAB_ROOT/c"
  run_lab_c 'zoxide add "$1/c" 2>&1' zo "$LAB_ROOT"
  [ "$status" -ne 0 ]
  cmp "$_ZO_DATA_DIR/db.zo" "$BATS_TEST_TMPDIR/db.before"
  run_lab_c 'zoxide query c 2>&1' zo
  [ "$status" -ne 0 ]
  cmp "$_ZO_DATA_DIR/db.zo" "$BATS_TEST_TMPDIR/db.before"
}

@test "query with no match exits 1 and prints a diagnostic on stderr, not stdout" {
  run_lab_c 'zoxide query no-such-dir-xyz 2>"$1/err"; echo "status=$?"; cat "$1/err"' zo "$BATS_TEST_TMPDIR"
  case $output in
    "status=1"*"no match found"*) ;;
    *) false ;;
  esac
}

@test "only newline and carriage return are refused: an ESC byte in a directory name is stored and printed raw" {
  esc=$(printf '\033')
  mkdir -p "$LAB_ROOT/red${esc}[31mtext"
  run_lab_c 'zoxide add "$1/red$2[31mtext" && zoxide query -l -a | grep -c "$2"' zo "$LAB_ROOT" "$esc"
  [ "$status" -eq 0 ]
  [ "$output" = 1 ]
}

@test "an entry stamped in the future counts as accessed just now and is ranked x4" {
  mkdir -p "$LAB_ROOT/ahead"
  # age -864000 puts last_accessed ten days after the current time
  run_lab_c '"$1" "$2" "$3" -864000 "$4/ahead" && zoxide query -l -s | sed "s/^ *//"' zo "$MKDB" "$_ZO_DATA_DIR" "$R1" "$LAB_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "4.0 $LAB_ROOT/ahead" ]
}
