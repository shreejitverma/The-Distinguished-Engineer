#!/usr/bin/env bats
# Tests for rbaudit.sh: the static freshness and shape audit for a directory of runbooks.

setup() {
  load ../lib/lab
  RBAUDIT="$BATS_TEST_DIRNAME/rbaudit.sh"
  DIR="$BATS_TEST_TMPDIR/runbooks"
  mkdir -p "$DIR"
  TODAY=2026-11-29
}

# mkrb NAME HEADER: write DIR/NAME.sh with a valid body and HEADER as its second line.
mkrb() {
  printf '#!/bin/sh\n%s\necho hello\n' "$2" >"$DIR/$1.sh"
  chmod +x "$DIR/$1.sh"
}

audit() {
  run_lab "$RBAUDIT" "$DIR" --today "$TODAY" "$@"
}

@test "a runbook with a complete, recent header is ok" {
  mkrb good '# runbook: owner=netperf tested=2026-11-01 modes=check,plan,apply'
  audit
  [ "$status" -eq 0 ]
  [ "$output" = "good.sh: ok" ]
}

@test "each problem is named, in file order, and any problem makes the exit status 1" {
  mkrb a_noheader '# just a comment'
  mkrb b_noowner '# runbook: tested=2026-11-01 modes=check'
  mkrb c_nocheck '# runbook: owner=x tested=2026-11-01 modes=apply'
  mkrb d_checkpoint '# runbook: owner=x tested=2026-11-01 modes=checkpoint,apply'
  mkrb e_baddate '# runbook: owner=x tested=2026-02-30 modes=check'
  mkrb f_shortdate '# runbook: owner=x tested=26-11-01 modes=check'
  mkrb g_nodate '# runbook: owner=x modes=check'
  mkrb h_future '# runbook: owner=x tested=2027-01-01 modes=check'
  mkrb i_stale '# runbook: owner=x tested=2026-08-01 modes=check'
  audit
  [ "$status" -eq 1 ]
  [ "$output" = "a_noheader.sh: NOHEADER
b_noowner.sh: NOOWNER
c_nocheck.sh: NOCHECK
d_checkpoint.sh: NOCHECK
e_baddate.sh: BADDATE
f_shortdate.sh: BADDATE
g_nodate.sh: BADDATE
h_future.sh: FUTURE
i_stale.sh: STALE" ]
}

@test "a missing execute bit and a syntax error are problems, and problems combine" {
  mkrb x_noexec '# runbook: owner=x tested=2026-11-01 modes=check'
  chmod -x "$DIR/x_noexec.sh"
  printf '#!/bin/sh\n# runbook: owner=x tested=2026-11-01 modes=check\nif then fi\n' >"$DIR/y_syntax.sh"
  chmod +x "$DIR/y_syntax.sh"
  mkrb z_many '# runbook: owner=x tested=2026-01-01 modes=apply'
  chmod -x "$DIR/z_many.sh"
  audit
  [ "$status" -eq 1 ]
  [ "$output" = "x_noexec.sh: NOTEXEC
y_syntax.sh: SYNTAX
z_many.sh: NOTEXEC,NOCHECK,STALE" ]
}

@test "the age limit is inclusive: 90 days old passes and 91 days old is stale" {
  mkrb edge90 '# runbook: owner=x tested=2026-08-31 modes=check'
  mkrb edge91 '# runbook: owner=x tested=2026-08-30 modes=check'
  audit
  [ "$status" -eq 1 ]
  [ "$output" = "edge90.sh: ok
edge91.sh: STALE" ]
  audit --max-age 91
  [ "$status" -eq 0 ]
}

@test "leap years are counted: 2024-02-28 to 2024-03-01 is 2 days, 2023 is 1, 2100 is 1, 2000 is 2" {
  mkrb leap '# runbook: owner=x tested=2024-02-28 modes=check'
  TODAY=2024-03-01
  audit --max-age 1
  [ "$status" -eq 1 ]
  [ "$output" = "leap.sh: STALE" ]
  audit --max-age 2
  [ "$status" -eq 0 ]
  mkrb leap '# runbook: owner=x tested=2023-02-28 modes=check'
  TODAY=2023-03-01
  audit --max-age 1
  [ "$status" -eq 0 ]
  mkrb leap '# runbook: owner=x tested=2100-02-28 modes=check'
  TODAY=2100-03-01
  audit --max-age 1
  [ "$status" -eq 0 ]
  mkrb leap '# runbook: owner=x tested=2000-02-28 modes=check'
  TODAY=2000-03-01
  audit --max-age 1
  [ "$status" -eq 1 ]
  audit --max-age 2
  [ "$status" -eq 0 ]
}

@test "the audit reads the scripts and never runs them" {
  printf '#!/bin/sh\n# runbook: owner=x tested=2026-11-01 modes=check\ntouch "%s/ran"\n' "$BATS_TEST_TMPDIR" >"$DIR/danger.sh"
  chmod +x "$DIR/danger.sh"
  audit
  [ "$status" -eq 0 ]
  [ "$output" = "danger.sh: ok" ]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "only DIR/*.sh files are audited" {
  printf 'notes\n' >"$DIR/README.md"
  printf '#!/bin/sh\n' >"$DIR/helper.bash"
  audit
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  mkrb only '# runbook: owner=x tested=2026-11-01 modes=check'
  audit
  [ "$status" -eq 0 ]
  [ "$output" = "only.sh: ok" ]
}

@test "without --today the audit uses the real date" {
  real_today=$(date +%Y-%m-%d)
  mkrb now "# runbook: owner=x tested=$real_today modes=check"
  run_lab "$RBAUDIT" "$DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "now.sh: ok" ]
}

@test "usage errors exit 2: no arguments, a missing directory, a bad date and a bad age" {
  run_lab "$RBAUDIT"
  [ "$status" -eq 2 ]
  run_lab "$RBAUDIT" "$BATS_TEST_TMPDIR/nonexistent"
  [ "$status" -eq 2 ]
  run_lab "$RBAUDIT" "$DIR" --today 2026-13-01
  [ "$status" -eq 2 ]
  run_lab "$RBAUDIT" "$DIR" --max-age x
  [ "$status" -eq 2 ]
  run_lab "$RBAUDIT" "$DIR" --bogus
  [ "$status" -eq 2 ]
}

@test "the lab's own runbooks pass; the library without a header is flagged" {
  run_lab "$RBAUDIT" "$BATS_TEST_DIRNAME" --today 2026-11-29
  [ "$status" -eq 1 ]
  [ "$output" = "cpulist.sh: NOHEADER
irqpin.sh: ok
rbaudit.sh: ok" ]
}

@test "every installed awk computes the same dates" {
  local a wrapper awks seen=0
  awks=$(lab_awks)
  mkrb edge90 '# runbook: owner=x tested=2026-08-31 modes=check'
  mkrb edge91 '# runbook: owner=x tested=2026-08-30 modes=check'
  while IFS= read -r a; do
    case $a in
      "busybox awk")
        wrapper=$BATS_TEST_TMPDIR/busybox-awk
        # shellcheck disable=SC2016 # "$@" belongs to the wrapper script
        printf '#!/bin/sh\nexec busybox awk "$@"\n' >"$wrapper"
        chmod +x "$wrapper"
        a=$wrapper
        ;;
      *) ;;
    esac
    RBAUDIT_AWK=$a audit
    [ "$status" -eq 1 ]
    [ "$output" = "edge90.sh: ok
edge91.sh: STALE" ]
    seen=$((seen + 1))
  done <<<"$awks"
  [ "$seen" -ge 1 ]
}
