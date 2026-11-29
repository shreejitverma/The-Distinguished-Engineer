#!/usr/bin/env bats
# Tests for prompt expansion semantics and prompt cost across shells.
# Interactive behavior is driven through prompt-drive.sh, which starts the shell under test with
# -i on a pipe; stdin is not a tty, so these tests cover prompt expansion, not line editing.

setup() {
  load ../lib/lab
  DRIVE="$BATS_TEST_DIRNAME/prompt-drive.sh"
  BENCH="$BATS_TEST_DIRNAME/prompt-bench.sh"
  WORK="$BATS_TEST_TMPDIR/work"
  HOMEDIR="$BATS_TEST_TMPDIR/home"
  CNT="$BATS_TEST_TMPDIR/count"
  mkdir -p "$WORK" "$HOMEDIR"
  : >"$CNT"
  # shellcheck disable=SC2016 # the name is data for the shell under test, not an expansion here
  EVIL='$(touch PWNED)'
  FAMILY=$(lab_shell_family)
  export LAB_SHELL="${LAB_SHELL:-sh}" DRIVE_HOME="$HOMEDIR" DRIVE_CWD="$WORK" CNT
}

# flags that keep the interactive shell from reading startup files and enable prompt substitution
drive_flags() {
  case $FAMILY in
    bash) echo '--norc --noprofile' ;;
    zsh | zsh-sh) echo '-f -o promptsubst' ;;
    dash | ksh93 | mksh | yash | busybox | posh) echo '' ;;
    *) false ;;
  esac
}

# drive PS1 [COMMAND...]: run the commands in an interactive shell whose PS1 is PS1
drive() {
  DRIVE_FLAGS=$(drive_flags)
  export DRIVE_FLAGS
  run_lab "$DRIVE" "$@"
}

# count_of PATTERN: how many times the grep pattern occurs in $output
count_of() {
  local matches line n=0
  matches=$(printf '%s\n' "$output" | grep -o -e "$1" || true)
  while IFS= read -r line; do
    [ -z "$line" ] || n=$((n + 1))
  done <<<"$matches"
  echo "$n"
}

# bash_at_least MAJOR MINOR: true when the bash under test is at least that version
bash_at_least() {
  local v rest major minor
  v=$(lab_shell_version)
  major=${v%%.*}
  rest=${v#*.}
  minor=${rest%%.*}
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; }
}

@test "-c shells are not interactive and an interactive shell has i in \$-" {
  run_lab_c 'case $- in *i*) echo interactive ;; *) echo batch ;; esac'
  [ "$status" -eq 0 ]
  [ "$output" = batch ]
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  drive '<F:$->' true
  [ "$status" -eq 0 ]
  n=$(count_of '<F:[0-9A-Za-z]*i[0-9A-Za-z]*>')
  if [ "$FAMILY" = posh ]; then
    # posh does not expand PS1 at all, so `$-` is printed as typed
    [ "$n" -eq 0 ]
    n=$(count_of '<F:[$]->')
  fi
  [ "$n" -ge 1 ]
}

@test "bash unsets an inherited PS1 and PS2 in a non-interactive shell; the other shells keep them" {
  export PS1=one PS2=two
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'echo "PS1=${PS1-unset} PS2=${PS2-unset}"'
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash) [ "$output" = "PS1=unset PS2=unset" ] ;;
    zsh | zsh-sh | dash | ksh93) [ "$output" = "PS1=one PS2=two" ] ;;
    mksh | yash | busybox | posh)
      [ "$output" = "PS1=one PS2=two" ] || [ "$output" = "PS1=unset PS2=unset" ]
      ;;
    *) false ;;
  esac
}

@test "the value of PS4 is written before each traced command" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'PS4="<X> "; set -x; true'
  [ "$status" -eq 0 ]
  [ "$output" = "<X> true" ]
}

@test "a command substitution in PS1 runs once for every prompt that is printed" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  drive '<P$(printf x >>"$CNT")>' 'true' 'true' 'true'
  [ "$status" -eq 0 ]
  printed=$(count_of '<P>')
  forks=$(wc -c <"$CNT")
  if [ "$FAMILY" = posh ]; then
    # posh does not expand PS1: the text is printed as typed and the substitution never runs
    [ "$printed" -eq 0 ]
    [ "$((forks))" -eq 0 ]
    n=$(count_of '<P[$](printf x >>"[$]CNT")>')
    [ "$n" -ge 4 ]
  else
    [ "$printed" -ge 4 ]
    [ "$((forks))" -eq "$printed" ]
  fi
}

@test "the exit status of the last command is visible in PS1 and survives a failing substitution" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  drive '<S:$?:$(false)>' '(exit 3)' 'echo rc=$?'
  [ "$status" -eq 0 ]
  n=$(count_of '<S:3:>')
  if [ "$FAMILY" = posh ]; then
    # posh does not expand PS1, so the prompt is printed as typed; the command status is untouched
    [ "$n" -eq 0 ]
    n=$(count_of '<S:[$]?:[$](false)>')
    [ "$n" -ge 2 ]
  else
    [ "$n" -eq 1 ]
  fi
  case $output in
    *rc=3*) ;;
    *) false ;;
  esac
}

@test "PS2 is expanded each time a command line continues" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  export DRIVE_PS2='<C$(echo x)>'
  drive '<P>' "echo 'a" "b'"
  [ "$status" -eq 0 ]
  n=$(count_of '<Cx>')
  if [ "$FAMILY" = posh ]; then
    # posh does not expand PS2 either
    [ "$n" -eq 0 ]
    n=$(count_of '<C[$](echo x)>')
  fi
  [ "$n" -eq 1 ]
}

@test "exclamation-mark expansion in PS1 is a shell-specific extension, not a universal rule" {
  drive '<B:!|!!>' true true
  [ "$status" -eq 0 ]
  number=$(count_of '<B:[0-9][0-9]*|![>]')
  literal=$(count_of '<B:!|!![>]')
  case $FAMILY in
    bash)
      run_lab_c '[ -o posix ]'
      if [ "$status" -eq 0 ]; then
        [ "$number" -ge 1 ]
        [ "$literal" -eq 0 ]
      else
        [ "$number" -eq 0 ]
        [ "$literal" -ge 1 ]
      fi
      ;;
    ksh93 | mksh)
      [ "$number" -ge 1 ]
      [ "$literal" -eq 0 ]
      ;;
    dash | zsh | zsh-sh | yash)
      [ "$number" -eq 0 ]
      [ "$literal" -ge 1 ]
      ;;
    busybox | posh)
      [ "$((number + literal))" -ge 1 ]
      ;;
    *) false ;;
  esac
}

@test "only bash and BusyBox ash decode the backslash escape for the directory basename" {
  drive '<W:\W>' true
  [ "$status" -eq 0 ]
  decoded=$(count_of '<W:work>')
  case $FAMILY in
    # BusyBox decodes prompt escapes in its line editor, which also runs on a pipe
    bash | busybox) [ "$decoded" -ge 1 ] ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | posh) [ "$decoded" -eq 0 ] ;;
    *) false ;;
  esac
}

@test "bash 4.4 added PS0, printed after a command is read and before it runs" {
  # shellcheck disable=SC2030 # each test runs in its own subshell; the export is meant to stay there
  export PS0='<ps0>'
  drive '<P>' 'echo hi'
  [ "$status" -eq 0 ]
  seen=$(count_of '<ps0>')
  case $FAMILY in
    bash)
      if bash_at_least 4 4; then
        [ "$seen" -eq 2 ]
      else
        [ "$seen" -eq 0 ]
      fi
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ "$seen" -eq 0 ] ;;
    *) false ;;
  esac
}

@test "PROMPT_COMMAND runs before every prompt in bash and does not disturb the exit status" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  export PROMPT_COMMAND='printf "pc:%s\n" "$?"; false'
  drive '<P>' '(exit 3)' 'echo rc=$?'
  [ "$status" -eq 0 ]
  hooks=$(count_of 'pc:[0-9][0-9]*')
  prompts=$(count_of '<P>')
  case $FAMILY in
    bash)
      [ "$hooks" -eq "$prompts" ]
      n=$(count_of 'pc:3')
      [ "$n" -eq 1 ]
      case $output in
        *rc=3*) ;;
        *) false ;;
      esac
      ;;
    yash) [ "$hooks" -ge 1 ] ;;
    zsh | zsh-sh | dash | ksh93 | mksh | busybox | posh) [ "$hooks" -eq 0 ] ;;
    *) false ;;
  esac
}

@test "zsh runs precmd before every prompt with the exit status intact; other shells ignore it" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  drive '<P>' 'precmd() { printf "pc:%s\n" "$?"; }' '(exit 3)' 'echo rc=$?'
  [ "$status" -eq 0 ]
  hooks=$(count_of 'pc:[0-9][0-9]*')
  case $FAMILY in
    zsh | zsh-sh)
      [ "$hooks" -ge 3 ]
      n=$(count_of 'pc:3')
      [ "$n" -eq 1 ]
      case $output in
        *rc=3*) ;;
        *) false ;;
      esac
      ;;
    bash | dash | ksh93 | mksh | yash | busybox | posh) [ "$hooks" -eq 0 ] ;;
    *) false ;;
  esac
}

@test "a directory name that looks like a command substitution runs when it is baked into PS1" {
  mkdir -p "$WORK/$EVIL"
  # shellcheck disable=SC2016 # the assignment must be expanded by the shell under test
  drive '<P>' "cd '\$(touch PWNED)'" 'PS1="<U:$PWD>"' 'true'
  [ "$status" -eq 0 ]
  if [ "$FAMILY" = posh ]; then
    # posh never expands the stored value, so nothing runs
    [ ! -e "$WORK/$EVIL/PWNED" ]
  else
    [ -e "$WORK/$EVIL/PWNED" ]
  fi
}

@test "the same directory name is inert when PS1 holds a reference instead of the value" {
  mkdir -p "$WORK/$EVIL"
  # shellcheck disable=SC2016 # the assignment must be expanded by the shell under test
  drive '<P>' "cd '\$(touch PWNED)'" "PS1='<S:\$PWD>'" 'true'
  [ "$status" -eq 0 ]
  [ ! -e "$WORK/$EVIL/PWNED" ]
  if [ "$FAMILY" = posh ]; then
    # posh prints the reference itself, not the directory name
    n=$(count_of '<S:[$]PWD>')
  else
    n=$(count_of '<S:[^>]*PWNED)>')
  fi
  [ "$n" -ge 1 ]
}

@test "the built-in directory escapes quote the directory name instead of executing it" {
  mkdir -p "$WORK/$EVIL"
  # shellcheck disable=SC2016 # the prompt string is data for the shell under test
  case $FAMILY in
    bash) ps1='<D:\w>' ;;
    zsh) ps1='<D:%~>' ;;
    zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) ps1='<D:$PWD>' ;;
    *) false ;;
  esac
  drive "$ps1" "cd '\$(touch PWNED)'" true
  [ "$status" -eq 0 ]
  [ ! -e "$WORK/$EVIL/PWNED" ]
  if [ "$FAMILY" = posh ]; then
    # posh prints the reference itself, not the directory name
    n=$(count_of '<D:[$]PWD>')
  else
    n=$(count_of '<D:[^>]*PWNED)>')
  fi
  [ "$n" -ge 1 ]
}

@test "control bytes in a directory name reach the terminal raw, except through the directory escapes of bash 5.2 or later" {
  local esc
  esc=$(printf '\033')
  mkdir -p "$WORK/x${esc}[31mred"
  # shellcheck disable=SC2016 # the prompt string is data for the shell under test
  case $FAMILY in
    bash) ps1='<E:\w>' ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) ps1='<E:$PWD>' ;;
    *) false ;;
  esac
  drive "$ps1" 'cd x*' true
  [ "$status" -eq 0 ]
  raw=no
  visible=no
  case $output in *"x${esc}[31mred>"*) raw=yes ;; *) ;; esac
  case $output in *'x^[[31mred>'*) visible=yes ;; *) ;; esac
  if [ "$FAMILY" = posh ]; then
    # posh prints the reference `$PWD` as typed, so no directory name reaches the terminal at all
    [ "$raw" = no ]
    [ "$visible" = no ]
    n=$(count_of '<E:[$]PWD>')
    [ "$n" -ge 1 ]
  elif [ "$FAMILY" = bash ] && bash_at_least 5 2; then
    [ "$raw" = no ]
    [ "$visible" = yes ]
  else
    [ "$raw" = yes ]
    [ "$visible" = no ]
  fi
}

@test "bash times each command with no fork: PS0 stores the start, PROMPT_COMMAND subtracts" {
  [ "$FAMILY" = bash ] || skip "PS0 and EPOCHREALTIME are bash features"
  bash_at_least 5 0 || skip "EPOCHREALTIME needs bash 5.0"
  # the subscript of an unset array is evaluated arithmetically, so the assignment runs in the
  # current shell and the expansion itself is empty text
  # shellcheck disable=SC2016,SC2031 # the code belongs to the shell under test
  export PS0='${__z[__t0=${EPOCHREALTIME/./}]}'
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  drive '<d:${__dur_us-none}>' \
    '__dur() { local rc=$?; if [ -n "${__t0+x}" ]; then __dur_us=$((${EPOCHREALTIME/./} - __t0)); unset __t0; fi; return "$rc"; }' \
    'PROMPT_COMMAND=__dur' 'sleep 0.3' '(exit 4)' 'echo rc=$?'
  [ "$status" -eq 0 ]
  # PS0 printed nothing: no 16-digit microsecond timestamp appears anywhere in the output
  n=$(count_of '[0-9]\{16\}')
  [ "$n" -eq 0 ]
  # the prompt after `sleep 0.3` shows at least 250 ms, in microseconds
  longest=0
  values=$(printf '%s\n' "$output" | grep -o '<d:[0-9][0-9]*>' || true)
  values=$(printf '%s\n' "$values" | tr -d '<d:>' || true)
  while IFS= read -r v; do
    [ -z "$v" ] || [ "$v" -le "$longest" ] || longest=$v
  done <<<"$values"
  [ "$longest" -ge 250000 ]
  # the hook preserves the status of the command before it
  case $output in
    *rc=4*) ;;
    *) false ;;
  esac
}

@test "the benchmark rejects an unknown mode" {
  run_lab "$BENCH" bogus 1 /bin/true
  [ "$status" -eq 2 ]
}

@test "a command substitution costs a fork and an exec per prompt; parameter expansion costs neither" {
  local clk="$BATS_TEST_TMPDIR/clk" ext t0 t1 sub_ns exp_ns best
  "${CC:-cc}" -O1 -o "$clk" "$BATS_TEST_DIRNAME/clk.c"
  ext=$(type -P basename)
  [ -x "$ext" ]
  cd "$WORK"

  t0=$("$clk")
  run_lab "$BENCH" subst 500 "$ext"
  t1=$("$clk")
  [ "$status" -eq 0 ]
  [ "$output" = "subst work" ]
  sub_ns=$((t1 - t0))

  best=
  for _ in 1 2 3; do
    t0=$("$clk")
    run_lab "$BENCH" expand 500 "$ext"
    t1=$("$clk")
    [ "$status" -eq 0 ]
    [ "$output" = "expand work" ]
    exp_ns=$((t1 - t0))
    if [ -z "$best" ] || [ "$exp_ns" -lt "$best" ]; then
      best=$exp_ns
    fi
  done
  echo "# $FAMILY: 500 x \$(basename) = $((sub_ns / 1000000)) ms, 500 x \${PWD##*/} = $((best / 1000000)) ms (best of 3)" >&3
  [ "$sub_ns" -ge "$((best * 5))" ]
}
