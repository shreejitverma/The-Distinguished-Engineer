#!/usr/bin/env bats
# Tests for the failure classes behind the incident reviews in the note, and for the controls that close them.

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  T=$BATS_TEST_TMPDIR
  RM_LOG=$T/rm.log
  export RM_LOG
  RM_CMD=$LAB_DIR/shim-rm.sh
  export RM_CMD
  unset CDPATH
  LC_ALL=C
  export LC_ALL
}

# make_app: create $T/app with three entries (one name has a space) and a copy of purge.sh.
make_app() {
  mkdir -p "$T/app"
  : >"$T/app/a"
  : >"$T/app/b c"
  cp "$LAB_DIR/purge.sh" "$T/app/purge.sh"
  chmod +x "$T/app/purge.sh"
}

# expect_log ARG...: succeed when the rm test double logged exactly ARG..., one per line.
expect_log() {
  local got want
  got=$(cat "$RM_LOG")
  want=$(printf '%s\n' "$@")
  [ "$got" = "$want" ]
}

# cd_fail_status: the status a failed cd returns in the shell under test.
# POSIX only requires a non-zero status; dash, BusyBox ash, mksh and yash return 2, the others 1.
cd_fail_status() {
  case $(lab_shell_family) in
    dash | busybox | mksh | yash) echo 2 ;;
    *) echo 1 ;;
  esac
}

# has_line FILE TEXT: succeed when FILE holds a line exactly equal to TEXT.
has_line() {
  grep -Fx -e "$2" "$1" >/dev/null
}

# --- Steam for Linux: an empty variable in rm -rf "$VAR/"* -----------------

@test "purge unsafe, started by absolute path, deletes only the script's own directory" {
  make_app
  run_lab "$T/app/purge.sh" unsafe
  [ "$status" -eq 0 ]
  expect_log -rf "$T/app/a" "$T/app/b c" "$T/app/purge.sh"
}

@test "purge unsafe, started by a bare script name, expands to the entries of the filesystem root" {
  make_app
  cd "$T/app"
  run_lab purge.sh unsafe
  [ "$status" -eq 0 ]
  first=$(sed -n 1p "$RM_LOG")
  [ "$first" = "-rf" ]
  if has_line "$RM_LOG" '/*'; then false; fi
  has_line "$RM_LOG" /etc
  has_line "$RM_LOG" /usr
  count=$(wc -l <"$RM_LOG")
  [ "$count" -gt 3 ]
  # no argument may point into the application directory: the root, not the app, was expanded
  if grep -F "$T" "$RM_LOG"; then false; fi
}

@test "the empty ROOT comes from a failed cd inside the command substitution" {
  make_app
  cd "$T/app"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'r=$(cd "${0%/*}" 2>/dev/null && echo "$PWD"); s=$?; echo "[$r] status=$s"' purge.sh
  [ "$status" -eq 0 ]
  want=$(cd_fail_status)
  [ "$output" = "[] status=$want" ]
  # with a slash in $0 the same code finds the directory
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'r=$(cd "${0%/*}" 2>/dev/null && echo "$PWD"); s=$?; echo "[$r] status=$s"' "$T/app/purge.sh"
  [ "$output" = "[$T/app] status=0" ]
}

@test "purge guarded refuses an empty ROOT and runs nothing" {
  make_app
  cd "$T/app"
  run_lab purge.sh guarded
  [ "$status" -ne 0 ]
  [ ! -e "$RM_LOG" ]
  case $output in
    *"ROOT is empty, refusing to delete"*) ;;
    *) false ;;
  esac
}

@test "purge guarded still works when ROOT is set" {
  make_app
  run_lab "$T/app/purge.sh" guarded
  [ "$status" -eq 0 ]
  expect_log -rf "$T/app/a" "$T/app/b c" "$T/app/purge.sh"
}

@test "purge marker refuses a directory without the marker file, even with a correct ROOT" {
  make_app
  run_lab "$T/app/purge.sh" marker
  [ "$status" -eq 3 ]
  [ ! -e "$RM_LOG" ]
}

@test "purge marker refuses when ROOT is empty because the filesystem root has no marker" {
  make_app
  : >"$T/app/.managed-by-purge"
  cd "$T/app"
  run_lab purge.sh marker
  [ "$status" -eq 3 ]
  [ ! -e "$RM_LOG" ]
}

@test "purge marker proceeds when the marker file exists" {
  make_app
  : >"$T/app/.managed-by-purge"
  run_lab "$T/app/purge.sh" marker
  [ "$status" -eq 0 ]
  expect_log -rf "$T/app/a" "$T/app/b c" "$T/app/purge.sh"
}

@test "purge rejects an unknown mode with status 2" {
  make_app
  run_lab "$T/app/purge.sh" bogus
  [ "$status" -eq 2 ]
  [ ! -e "$RM_LOG" ]
}

# --- Bumblebee: one stray space splits one path into two operands -----------

@test "an unquoted path with a stray space reaches rm as two operands" {
  # the install.sh line in the Bumblebee issue read: rm -rf /usr /lib/nvidia-current/xorg/xorg
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$RM_CMD" -rf /usr /lib/nvidia-current/xorg/xorg'
  [ "$status" -eq 0 ]
  expect_log -rf /usr /lib/nvidia-current/xorg/xorg
}

# --- safe-rm.sh: a guard that refuses before it deletes ---------------------

make_safe_root() {
  mkdir -p "$T/app/sub" "$T/outside"
  : >"$T/app/sub/file"
  : >"$T/outside/victim"
  SAFE_RM_ROOT=$T/app
  export SAFE_RM_ROOT
  SAFE=$LAB_DIR/safe-rm.sh
}

@test "safe-rm accepts operands inside the root and passes them to rm after --" {
  make_safe_root
  run_lab "$SAFE" "$T/app/sub/file" "$T/app/sub"
  [ "$status" -eq 0 ]
  expect_log -rf -- "$T/app/sub/file" "$T/app/sub"
}

@test "safe-rm refuses the Bumblebee operands" {
  make_safe_root
  run_lab "$SAFE" /usr /lib/nvidia-current/xorg/xorg
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
}

@test "safe-rm refuses a shell-expanded glob of the filesystem root" {
  make_safe_root
  SAFE_RM_MAX=1000
  export SAFE_RM_MAX SAFE
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'set -- /*; . "$SAFE"'
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
  case $output in
    *"outside SAFE_RM_ROOT"*) ;;
    *) false ;;
  esac
}

@test "safe-rm refuses the whole call when only one operand is outside the root" {
  make_safe_root
  run_lab "$SAFE" "$T/app/sub/file" "$T/outside/victim"
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
}

@test "safe-rm refuses the root itself" {
  make_safe_root
  run_lab "$SAFE" "$T/app"
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
}

@test "safe-rm refuses a sibling directory that shares the root's name as a prefix" {
  make_safe_root
  mkdir -p "$T/app-evil"
  : >"$T/app-evil/x"
  run_lab "$SAFE" "$T/app-evil/x"
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
}

@test "safe-rm refuses a dot-dot component that would escape the root" {
  make_safe_root
  run_lab "$SAFE" "$T/app/../outside/victim"
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
  run_lab "$SAFE" "$T/app/sub/../sub/file"
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
  case $output in
    *"operand has a . or .. component"*) ;;
    *) false ;;
  esac
}

@test "safe-rm refuses a path that reaches outside through a symlink, and accepts the symlink itself" {
  make_safe_root
  ln -s "$T/outside" "$T/app/link"
  run_lab "$SAFE" "$T/app/link/victim"
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
  run_lab "$SAFE" "$T/app/link"
  [ "$status" -eq 0 ]
  expect_log -rf -- "$T/app/link"
}

@test "safe-rm refuses empty, relative, and trailing-slash operands" {
  make_safe_root
  run_lab "$SAFE" ''
  [ "$status" -eq 64 ]
  run_lab "$SAFE" sub/file
  [ "$status" -eq 64 ]
  run_lab "$SAFE" "$T/app/sub/"
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
}

@test "safe-rm caps the number of operands" {
  make_safe_root
  SAFE_RM_MAX=2
  export SAFE_RM_MAX
  run_lab "$SAFE" "$T/app/sub/file" "$T/app/sub" "$T/app/link"
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
}

@test "safe-rm needs a root that is set, absolute, existing, and not shallow" {
  make_safe_root
  unset SAFE_RM_ROOT
  run_lab "$SAFE" "$T/app/sub/file"
  [ "$status" -eq 64 ]
  SAFE_RM_ROOT=relative/dir
  export SAFE_RM_ROOT
  run_lab "$SAFE" "$T/app/sub/file"
  [ "$status" -eq 64 ]
  SAFE_RM_ROOT=$T/does-not-exist
  run_lab "$SAFE" "$T/app/sub/file"
  [ "$status" -eq 64 ]
  SAFE_RM_ROOT=/usr
  run_lab "$SAFE" /usr/bin
  [ "$status" -eq 64 ]
  [ ! -e "$RM_LOG" ]
}

# --- GitLab 2017: a backup job that exits 0 with nothing in it --------------

@test "backup unsafe exits 0 and leaves an empty archive when the dump fails at once" {
  FAKE_MODE=fail-early DUMPER=$LAB_DIR/fake-dump.sh
  export FAKE_MODE DUMPER
  run_lab "$LAB_DIR/backup.sh" unsafe "$T/db.gz"
  [ "$status" -eq 0 ]
  [ -f "$T/db.gz" ]
  gzip -t "$T/db.gz"
  gzip -dc "$T/db.gz" >"$T/db.out"
  [ ! -s "$T/db.out" ]
}

@test "backup unsafe exits 0 and keeps a truncated archive when the dump dies midway" {
  FAKE_MODE=fail-late DUMPER=$LAB_DIR/fake-dump.sh
  export FAKE_MODE DUMPER
  run_lab "$LAB_DIR/backup.sh" unsafe "$T/db.gz"
  [ "$status" -eq 0 ]
  gzip -t "$T/db.gz"
  got=$(gzip -dc "$T/db.gz")
  [ "$got" = "row-1" ]
}

@test "backup safe fails and leaves no archive, marker, or temp file when the dump fails" {
  for mode in fail-early fail-late; do
    FAKE_MODE=$mode DUMPER=$LAB_DIR/fake-dump.sh
    export FAKE_MODE DUMPER
    run_lab "$LAB_DIR/backup.sh" safe "$T/db.gz"
    [ "$status" -eq 1 ]
    [ ! -e "$T/db.gz" ]
    [ ! -e "$T/db.gz.ok" ]
    [ ! -e "$T/db.gz.raw" ]
    [ ! -e "$T/db.gz.tmp" ]
  done
}

@test "backup safe publishes a verified archive and a marker when the dump succeeds" {
  FAKE_MODE=ok DUMPER=$LAB_DIR/fake-dump.sh NOW=1000
  export FAKE_MODE DUMPER NOW
  run_lab "$LAB_DIR/backup.sh" safe "$T/db.gz"
  [ "$status" -eq 0 ]
  gzip -t "$T/db.gz"
  got=$(gzip -dc "$T/db.gz")
  want=$(printf 'row-1\nrow-2\nrow-3')
  [ "$got" = "$want" ]
  stamp=$(cat "$T/db.gz.ok")
  [ "$stamp" = 1000 ]
  [ ! -e "$T/db.gz.raw" ]
  [ ! -e "$T/db.gz.tmp" ]
}

@test "backup safe refuses an empty dump" {
  printf '#!/bin/sh\nexit 0\n' >"$T/empty-dump.sh"
  chmod +x "$T/empty-dump.sh"
  DUMPER=$T/empty-dump.sh
  export DUMPER
  run_lab "$LAB_DIR/backup.sh" safe "$T/db.gz"
  [ "$status" -eq 1 ]
  [ ! -e "$T/db.gz" ]
}

@test "backup check distinguishes valid markers from missing, stale, and invalid ones" {
  : >"$T/db.gz.raw"
  : >"$T/db.gz.tmp"
  run_lab "$LAB_DIR/backup.sh" check "$T/db.gz" 100
  [ "$status" -eq 1 ]
  [ -f "$T/db.gz.raw" ]
  [ -f "$T/db.gz.tmp" ]
  case $output in
    *"no success marker"*) ;;
    *) false ;;
  esac
  printf '1000\n' >"$T/db.gz.ok"
  NOW=1200
  export NOW
  run_lab "$LAB_DIR/backup.sh" check "$T/db.gz" 100
  [ "$status" -eq 1 ]
  case $output in
    *"200 seconds old, limit is 100"*) ;;
    *) false ;;
  esac
  run_lab "$LAB_DIR/backup.sh" check "$T/db.gz" 200
  [ "$status" -eq 0 ]
  for invalid in '1+2' 01000 ''; do
    printf '%s\n' "$invalid" >"$T/db.gz.ok"
    run_lab "$LAB_DIR/backup.sh" check "$T/db.gz" 200
    [ "$status" -eq 1 ]
    case $output in
      *"invalid success marker"*) ;;
      *) false ;;
    esac
  done
  printf '1201\n' >"$T/db.gz.ok"
  run_lab "$LAB_DIR/backup.sh" check "$T/db.gz" 200
  [ "$status" -eq 1 ]
  case $output in
    *"success marker is in the future"*) ;;
    *) false ;;
  esac
}

@test "backup rejects a missing operand and an unknown mode with status 2" {
  run_lab "$LAB_DIR/backup.sh" unsafe
  [ "$status" -eq 2 ]
  run_lab "$LAB_DIR/backup.sh" bogus "$T/db.gz"
  [ "$status" -eq 2 ]
}

@test "fake-dump rejects an unknown mode" {
  FAKE_MODE=bogus
  export FAKE_MODE
  run_lab "$LAB_DIR/fake-dump.sh"
  [ "$status" -eq 2 ]
}

# --- Why set -e does not catch these: POSIX.1-2024 XCU 2.15 set -e ----------

@test "set -e exits on a plain failing command" {
  run_lab_c 'set -e; false; echo reached'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "set -e is ignored for an if condition, including inside a function the condition calls" {
  run_lab_c 'set -e; f() { false; echo reached; }; if f; then echo then; fi'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'reached\nthen')" ]
}

@test "set -e is ignored for the left side of && but not for its last command" {
  run_lab_c 'set -e; false && echo a; echo b'
  [ "$status" -eq 0 ]
  [ "$output" = b ]
  run_lab_c 'set -e; true && false; echo c'
  case $(lab_shell_family) in
    posh)
      # posh 0.14.1 ignores errexit for every command of an AND-OR list, the last one included
      [ "$status" -eq 0 ]
      [ "$output" = c ]
      ;;
    *)
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      ;;
  esac
}

@test "set -e is ignored for a command negated with !" {
  run_lab_c 'set -e; ! true; echo reached'
  [ "$status" -eq 0 ]
  [ "$output" = reached ]
}

@test "set -e exits the subshell but not the shell when a subshell is a pipeline stage" {
  run_lab_c 'set -e; (false; echo one) | cat; echo two'
  [ "$status" -eq 0 ]
  [ "$output" = two ]
}

@test "export X=\$(false) masks the failure but a separate assignment does not" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'set -e; export X=$(false); echo continued'
  [ "$status" -eq 0 ]
  [ "$output" = continued ]
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'set -e; X=$(false); export X; echo reached'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "command substitution inherits errexit according to the shell and mode" {
  local family mode=default
  family=$(lab_shell_family)
  if [ "$family" = bash ]; then
    run_lab_c 'if [ -o posix ]; then printf "%s\n" posix; else printf "%s\n" default; fi'
    [ "$status" -eq 0 ]
    mode=$output
  fi
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'set -e; y=$(false; echo inner); echo "got=$y"'
  case $family:$mode in
    bash:default | busybox:default)
      [ "$status" -eq 0 ]
      [ "$output" = "got=inner" ]
      ;;
    bash:posix | zsh:default | zsh-sh:default | dash:default | ksh93:default | mksh:default | yash:default | posh:default)
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      ;;
    *) false ;;
  esac
}

@test "bash POSIX mode and inherit_errexit preserve errexit inside substitutions" {
  local family version
  family=$(lab_shell_family)
  if [ "$family" = bash ]; then
    # shellcheck disable=SC2016 # the expansions belong to the shell under test
    run_lab_c 'set -o posix; set -e; y=$(false; echo inner); echo "got=$y"'
    [ "$status" -eq 1 ]
    [ -z "$output" ]
  fi
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'shopt -s inherit_errexit 2>/dev/null || exit 70; set -e; y=$(false; echo inner); echo "got=$y"'
  case $family in
    bash)
      version=$(lab_shell_version)
      case $version in
        3.* | 4.[0-3].*) [ "$status" -eq 70 ] ;;
        *)
          [ "$status" -eq 1 ]
          [ -z "$output" ]
          ;;
      esac
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ "$status" -eq 70 ] ;;
    *) false ;;
  esac
}

# --- Pipelines: the status of a pipeline is the last command's unless pipefail ---

@test "without pipefail the pipeline status is the last command's" {
  run_lab_c 'false | true; echo $?'
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
  run_lab_c '(exit 3) | (exit 4) | (exit 5); echo $?'
  [ "$output" = 5 ]
}

@test "pipefail selects the rightmost failure and can be feature-detected on older shells" {
  local family support
  family=$(lab_shell_family)
  run_lab_c 'if (set -o pipefail) 2>/dev/null; then echo supported; else echo unavailable; fi'
  [ "$status" -eq 0 ]
  support=$output
  case $family:$support in
    bash:supported | zsh:supported | zsh-sh:supported | ksh93:supported | mksh:supported | yash:supported | dash:supported | busybox:supported)
      run_lab_c 'set -o pipefail || exit 70; false | true; echo $?; (exit 3) | (exit 4) | true; echo $?; true | true; echo $?'
      [ "$status" -eq 0 ]
      [ "$output" = "$(printf '1\n4\n0')" ]
      ;;
    dash:unavailable | busybox:unavailable | posh:unavailable)
      # dash had the option backported in some packages, and ash builds can omit it.
      run_lab_c 'false | true; echo $?'
      [ "$status" -eq 0 ]
      [ "$output" = 0 ]
      ;;
    *) false ;;
  esac
}

# --- Expansion and exit-status facts the reviews depend on -----------------

@test "a null or unset parameter with the colon-question operator ends a non-interactive shell" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '(unset v; echo before; echo "${v:?boom}"; echo after) 2>&1; echo "inner=$?"'
  [ "$status" -eq 0 ]
  case $output in
    before*) ;;
    *) false ;;
  esac
  case $output in
    *after*) false ;;
    *boom*$'\n'inner=*) [ "${output##*inner=}" -gt 0 ] ;;
    *) false ;;
  esac
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '(v=; echo "${v:?boom}"; echo after) 2>&1; echo "inner=$?"'
  [ "$status" -eq 0 ]
  case $output in
    *after*) false ;;
    *boom*$'\n'inner=*) [ "${output##*inner=}" -gt 0 ] ;;
    *) false ;;
  esac
  # without the colon a set-but-null value passes
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'v=; echo "[${v?boom}]"'
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "an unmatched glob stays literal in POSIX shells and is an error in native zsh" {
  local family
  family=$(lab_shell_family)
  mkdir "$T/empty"
  cd "$T/empty"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'set -- ./*; echo "$#:$1"'
  case $family in
    zsh)
      [ "$status" -eq 1 ]
      case $output in
        *': no matches found: ./*') ;;
        *) false ;;
      esac
      ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      [ "$status" -eq 0 ]
      [ "$output" = "1:./*" ]
      ;;
    *) false ;;
  esac
}

@test "a failed cd does not stop a script that is not running under set -e" {
  run_lab_c 'cd /no/such/directory 2>/dev/null; echo "continued status=$?"'
  [ "$status" -eq 0 ]
  want=$(cd_fail_status)
  [ "$output" = "continued status=$want" ]
  run_lab_c 'set -e; cd /no/such/directory 2>/dev/null; echo continued'
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "a missing command is status 127 and a non-executable file is status 126" {
  : >"$T/plain"
  chmod 644 "$T/plain"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'no-such-command-xyz 2>/dev/null; echo $?'
  [ "$output" = 127 ]
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$0" 2>/dev/null; echo $?' "$T/plain"
  [ "$output" = 126 ]
}

# --- review-check.sh: a review is a document whose properties can be checked ---

write_good_review() {
  cat >"$T/review.md" <<'EOT'
# Review: purge script deleted a data directory

## Summary
A cleanup script ran with an empty variable.

## Impact
One host lost its cache directory.

## Timeline
- 10:00 script started

## Contributing factors
- The script derived its root from $0 and did not check the result.

## Detection
A customer reported it.

## Action items
- prevent | platform-team | 2026-12-15 | Replace rm -rf with the safe-rm wrapper in the golden path
- detect | alice | 2026-12-20 | Alert when a cleanup job removes more than 100 files
EOT
}

@test "review-check accepts a complete review" {
  write_good_review
  run_lab "$LAB_DIR/review-check.sh" "$T/review.md"
  [ "$status" -eq 0 ]
  [ "$output" = "review-check: ok" ]
}

@test "review-check reports a missing section and a missing prevent item" {
  write_good_review
  grep -v '^## Detection' "$T/review.md" >"$T/step.md"
  grep -v '^- prevent' "$T/step.md" >"$T/bad.md"
  run_lab "$LAB_DIR/review-check.sh" "$T/bad.md"
  [ "$status" -eq 1 ]
  case $output in
    *"FINDING missing-section: Detection"*) ;;
    *) false ;;
  esac
  case $output in
    *"FINDING no-prevent-item"*) ;;
    *) false ;;
  esac
}

@test "review-check reports an item without an owner, a date, or a valid type" {
  write_good_review
  {
    cat "$T/review.md"
    printf '%s\n' '- prevent |  | 2026-12-30 | owner is blank'
    printf '%s\n' '- detect | bob | soon | date is not a date'
    printf '%s\n' '- fix | carol | 2026-12-31 | type is not in the list'
  } >"$T/bad.md"
  run_lab "$LAB_DIR/review-check.sh" "$T/bad.md"
  [ "$status" -eq 1 ]
  case $output in
    *"FINDING no-owner: prevent |  | 2026-12-30 | owner is blank"*) ;;
    *) false ;;
  esac
  case $output in
    *"FINDING bad-due-date: detect | bob | soon"*) ;;
    *) false ;;
  esac
  case $output in
    *"FINDING bad-type: fix"*) ;;
    *) false ;;
  esac
  case $output in
    *"review-check: 3 finding(s)"*) ;;
    *) false ;;
  esac
}

@test "review-check rejects action items that rely on vigilance and blame language" {
  write_good_review
  {
    cat "$T/review.md"
    printf '%s\n' '- process | dave | 2026-12-30 | Engineers must Be More Careful with rm'
    printf '%s\n' 'Root cause: human error.'
  } >"$T/bad.md"
  run_lab "$LAB_DIR/review-check.sh" "$T/bad.md"
  [ "$status" -eq 1 ]
  case $output in
    *"FINDING vigilance-item: Engineers must Be More Careful with rm"*) ;;
    *) false ;;
  esac
  case $output in
    *"FINDING blame-language: Root cause: human error."*) ;;
    *) false ;;
  esac
}

@test "review-check reports an unreadable file with status 2" {
  run_lab "$LAB_DIR/review-check.sh" "$T/no-such-review.md"
  [ "$status" -eq 2 ]
}

@test "purge refuses to run without an explicit recorder" {
  make_app
  mkdir "$T/bin"
  ln -s "$RM_CMD" "$T/bin/rm"
  PATH=$T/bin:$PATH
  export PATH
  unset RM_CMD
  run_lab "$T/app/purge.sh" unsafe
  [ "$status" -eq 2 ]
  [ "$output" = "purge: RM_CMD must name the argument recorder" ]
  [ ! -e "$RM_LOG" ]
}
