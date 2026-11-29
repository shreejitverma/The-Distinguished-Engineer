#!/usr/bin/env bats
# Tests for fork avoidance: which constructs start a process, which do not, and what replaces them.
# fork-probe.sh logs every utility the shell starts through a PATH search, so "starts a process"
# is counted, not timed; no test depends on how fast anything runs.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/fork-probe.sh"
  PIDECHO="$BATS_TEST_DIRNAME/pidecho.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
}

# probe_count VARIANT N: run the probe's count mode; sets execs, args and result.
probe_count() {
  run_lab "$PROBE" count "$1" "$2"
  [ "$status" -eq 0 ]
  execs=${output#*execs=}
  execs=${execs%% *}
  args=${output#*args=}
  args=${args%% *}
  result=${output#*result=}
}

# where_of KIND: run the probe's where mode; sets parent to same, other or none.
where_of() {
  run_lab "$PROBE" where "$1"
  [ "$status" -eq 0 ]
  parent=${output##*parent=}
}

# version_ge MAJOR MINOR: whether the version the shell under test reports is at least MAJOR.MINOR.
version_ge() {
  local v major minor
  v=$(lab_shell_version)
  major=${v%%.*}
  minor=${v#*.}
  minor=${minor%%[!0-9]*}
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; }
}

# exec_mode CODE: run CODE under the shell under test, with pidecho.sh as $1; sets mode to exec
# when pidecho.sh ran with the shell's own pid (the shell replaced itself) and fork when it got a new pid.
exec_mode() {
  run_lab_c "$1" sh "$PIDECHO"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  if [ "${lines[0]}" = "${lines[1]}" ]; then mode="exec"; else mode="fork"; fi
}

# --- Per-item loops: a utility costs one process per call, an expansion costs none ---

@test "basename through the utility starts one process per call, a parameter expansion starts none and gives the same values" {
  probe_count basename-ext 25
  ext_execs=$execs
  ext_result=$result
  probe_count basename-pe 25
  [ "$ext_execs" -eq 25 ]
  [ "$execs" -eq 0 ]
  [ "$ext_result" = "$result" ]
  [ "$result" = "191:lib25.so" ]
}

@test "dirname through the utility starts one process per call, a parameter expansion starts none and gives the same values" {
  probe_count dirname-ext 25
  ext_execs=$execs
  ext_result=$result
  probe_count dirname-pe 25
  [ "$ext_execs" -eq 25 ]
  [ "$execs" -eq 0 ]
  [ "$ext_result" = "$result" ]
  [ "$result" = "350:/usr/local/lib" ]
}

@test "expr starts one process per call, arithmetic expansion starts none and gives the same values" {
  probe_count arith-ext 25
  ext_execs=$execs
  ext_result=$result
  probe_count arith-pe 25
  [ "$ext_execs" -eq 25 ]
  [ "$execs" -eq 0 ]
  [ "$ext_result" = "$result" ]
  [ "$result" = "42:26" ]
}

@test "cut in a pipeline starts one process per call, two parameter expansions start none and give the same values" {
  probe_count field-ext 25
  ext_execs=$execs
  ext_result=$result
  probe_count field-pe 25
  [ "$ext_execs" -eq 25 ]
  [ "$execs" -eq 0 ]
  [ "$ext_result" = "$result" ]
  [ "$result" = "66:b25" ]
}

@test "head starts one process per call, read starts none and gives the same line" {
  probe_count line-ext 25
  ext_execs=$execs
  ext_result=$result
  probe_count line-read 25
  [ "$ext_execs" -eq 25 ]
  [ "$execs" -eq 0 ]
  [ "$ext_result" = "$result" ]
  [ "$result" = "250:first line" ]
}

@test "the builtins [ test echo true and pwd start no process even with same-named utilities first on PATH" {
  probe_count builtins 10
  [ "$execs" -eq 0 ]
  [ "$result" = "20:ok" ]
  probe_count noop 10
  [ "$execs" -eq 0 ]
}

# --- Batching: one process for many items ---

@test "one process per item, per argument list of five, or per argument list that fits: the item total is the same" {
  probe_count batch-each 25
  [ "$execs" -eq 25 ]
  [ "$args" -eq 25 ]
  probe_count batch-xargs 25
  [ "$execs" -eq 1 ]
  [ "$args" -eq 25 ]
  probe_count batch-xargs-n5 25
  [ "$execs" -eq 5 ]
  [ "$args" -eq 25 ]
}

@test "find -exec with + batches the files into one process, with a semicolon it starts one per file" {
  probe_count batch-find-plus 25
  [ "$execs" -eq 1 ]
  [ "$args" -eq 25 ]
  probe_count batch-find-semi 25
  [ "$execs" -eq 25 ]
  [ "$args" -eq 25 ]
}

# --- Where a construct runs ---

@test "a group runs in this shell, a subshell and a command substitution run in a forked child except in ksh93" {
  where_of group
  [ "$parent" = same ]
  where_of subshell
  sub=$parent
  where_of cmdsub
  cs=$parent
  case $(lab_shell_family) in
    ksh93)
      # ksh93 runs a subshell and a command substitution as virtual subshells in the same process
      [ "$sub" = same ]
      [ "$cs" = same ]
      ;;
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | dash)
      [ "$sub" = other ]
      [ "$cs" = other ]
      ;;
    *) false ;;
  esac
}

@test "the last stage of a pipeline runs in this shell only in zsh and ksh93" {
  where_of pipelast
  case $(lab_shell_family) in
    zsh | ksh93) [ "$parent" = same ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | dash) [ "$parent" = other ] ;;
    *) false ;;
  esac
}

@test "bash 4.2 and later run the last stage in this shell with lastpipe, no other shell has shopt" {
  case $(lab_shell_family) in
    bash)
      where_of lastpipe
      if version_ge 4 2; then
        [ "$parent" = same ]
      else
        [ "$parent" = other ]
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      run_lab_c 'if command -v shopt >/dev/null 2>&1; then echo found; else echo missing; fi'
      [ "$status" -eq 0 ]
      [ "$output" = missing ]
      ;;
    *) false ;;
  esac
}

@test "the brace form of command substitution runs in this shell where it exists and is an error elsewhere" {
  supported=no
  case $(lab_shell_family) in
    ksh93 | mksh) supported=yes ;;
    bash)
      if version_ge 5 3; then supported=yes; fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | dash) ;;
    *) false ;;
  esac
  if [ "$supported" = yes ]; then
    where_of funsub
    [ "$parent" = same ]
  else
    # shellcheck disable=SC2016 # the expansion belongs to the shell under test
    run_lab_c 'eval "x=\${ true; }"'
    [ "$status" -ne 0 ]
  fi
}

# shellcheck disable=SC2016 # the expansions belong to the shell under test
@test "a group keeps an assignment, a subshell and a command substitution lose it" {
  run_lab_c 'x=0; { x=1; }; g=$x; x=0; ( x=2 ); s=$x; x=0; : "$(x=3)"; c=$x; printf "%s %s %s\n" "$g" "$s" "$c"'
  [ "$status" -eq 0 ]
  [ "$output" = "1 0 0" ]
}

# --- Exec in place: the last command needs no fork ---

# shellcheck disable=SC2016 # the expansions belong to the shell under test
@test "the last command of sh -c replaces the shell in most shells and is forked in others" {
  exec_mode 'echo "$$"; "$1"'
  case $(lab_shell_family) in
    bash)
      if version_ge 5 1; then
        [ "$mode" = exec ]
      else
        [ "$mode" = fork ]
      fi
      ;;
    zsh | zsh-sh | ksh93 | yash | busybox) [ "$mode" = exec ] ;;
    mksh | posh) [ "$mode" = fork ] ;;
    dash)
      # dash 0.5.12 forks and dash 0.5.13.5 execs it in place, and dash reports no version, so both are accepted
      [ "$mode" = exec ] || [ "$mode" = fork ]
      ;;
    *) false ;;
  esac
}

# shellcheck disable=SC2016 # the expansions belong to the shell under test
@test "an installed trap handler makes the shells that exec the last command fork it" {
  exec_mode 'trap : USR1; echo "$$"; "$1"'
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | busybox | dash | mksh | posh | yash) [ "$mode" = fork ] ;;
    ksh93)
      # ksh93u+ 2012 execs in place even with a trap installed; ksh93u+m 1.0.10 forks (both measured)
      case $(lab_shell_version) in
        *93u+m*) [ "$mode" = fork ] ;;
        *) [ "$mode" = exec ] ;;
      esac
      ;;
    *) false ;;
  esac
}

# --- Faster only where the shell has it: $(<file) ---

@test "a command substitution holding only a redirection reads the file in bash, zsh, ksh93 and mksh and is empty elsewhere" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'printf hello >"$1"; x=$(<"$1"); printf "[%s]\n" "$x"' sh "$BATS_TEST_TMPDIR/f"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh) [ "$output" = "[hello]" ] ;;
    dash | yash | posh | busybox) [ "$output" = "[]" ] ;;
    *) false ;;
  esac
}

# --- The forkless basename and dirname ---

@test "fa_basename and fa_dirname agree with the utilities on every input, and the naive expansions do not" {
  run_lab "$PROBE" edge
  [ "$status" -eq 0 ]
  [[ "$output" != *MISMATCH* ]]
  [[ "$output" == *"checked=23 mismatches=0" ]]
  # a trailing slash: basename gives b, the naive ${x##*/} gives nothing, and dirname gives a, the naive ${x%/*} gives a/b
  [[ "$output" == *"input=<a/b/> suffix=<> basename=<b> fa=<b> naive=<> dirname=<a> fa=<a> naive=<a/b>"* ]]
  # no slash: dirname gives ., the naive ${x%/*} gives the string back
  [[ "$output" == *"input=<a> suffix=<> basename=<a> fa=<a> naive=<a> dirname=<.> fa=<.> naive=<a>"* ]]
  # a suffix identical to the whole name is not removed
  [[ "$output" == *"input=<.txt> suffix=<.txt> basename=<.txt> fa=<.txt>"* ]]
}

# --- The probe itself ---

@test "run mode prints the same values without logging, and rejects what it cannot run" {
  run_lab "$PROBE" run basename-pe 25
  [ "$status" -eq 0 ]
  [ "$output" = "variant=basename-pe n=25 result=191:lib25.so" ]
  run_lab "$PROBE" run batch-each 3
  [ "$status" -eq 2 ]
  run_lab "$PROBE" count no-such-variant 3
  [ "$status" -eq 2 ]
  run_lab "$PROBE" where no-such-kind
  [ "$status" -eq 2 ]
  run_lab "$PROBE" no-such-mode
  [ "$status" -eq 2 ]
}

# --- What a fork costs depends on what the parent holds ---

@test "fork hands the child a copy of the parent's memory, exec and posix_spawn run the program, and a failing program is counted" {
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$BATS_TEST_TMPDIR/forkcost" "$BATS_TEST_DIRNAME/forkcost.c"
  if [ -x /bin/true ]; then t=/bin/true; else t=/usr/bin/true; fi
  if [ -x /bin/false ]; then f=/bin/false; else f=/usr/bin/false; fi
  run "$BATS_TEST_TMPDIR/forkcost" 8 20 "$t"
  [ "$status" -eq 0 ]
  [[ "$output" == "mib=8 iters=20 fork_us="* ]]
  [[ "$output" == *" bad=0" ]]
  # with a program that exits 1, the 20 exec children and the 20 spawned children fail; the 20 forked children still pass
  run "$BATS_TEST_TMPDIR/forkcost" 8 20 "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *" bad=40" ]]
}
