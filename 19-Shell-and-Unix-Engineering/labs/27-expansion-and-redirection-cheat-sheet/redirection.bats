#!/usr/bin/env bats
# Tests for the redirection half of the cheat sheet (POSIX.1-2024 XCU 2.7 and 2.8.1).
# shellcheck disable=SC2016 # the code strings belong to the shell under test

setup() {
  load ../lib/lab
  LEDGER="$BATS_TEST_DIRNAME/redirection-ledger.sh"
  mkdir "$BATS_TEST_TMPDIR/work"
  WORK="$BATS_TEST_TMPDIR/work"
}

@test "the redirection ledger shows left-to-right order, noclobber, read-write, quoting and here-documents" {
  run_lab "$LEDGER" "$WORK"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'file-first: out,err,' ]
  [ "${lines[1]}" = 'dup-first: captured=err file=out,' ]
  [ "${lines[2]}" = 'noclobber: refused=yes override=y devnull=ok' ]
  [ "${lines[3]}" = 'readwrite: Zbcdef' ]
  [ "${lines[4]}" = 'quoted-digit: file=2' ]
  [ "${lines[5]}" = 'quoted-operator: out=2>quoted-operator created=no' ]
  [ "${lines[6]}" = 'closed-fd: failed' ]
  [ "${lines[7]}" = 'heredoc-unquoted: ab 6 $x' ]
  [ "${lines[8]}" = 'heredoc-quoted: $x $((2 * 3)) \$x' ]
}

@test ">> appends and noclobber does not stop it" {
  printf 'one\n' >"$WORK/log"
  run_lab_c 'cd "$1" || exit 2; set -C; echo two >>log; cat log' lab "$WORK"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = one ]
  [ "${lines[1]}" = two ]
}

@test "noclobber refuses to truncate an existing file and leaves it intact" {
  printf 'keep\n' >"$WORK/precious"
  run_lab_c 'cd "$1" || exit 2; set -C; (echo gone >precious) 2>/dev/null; echo "status=$?"; cat precious' lab "$WORK"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = keep ]
  [ "${lines[0]}" != 'status=0' ]
}

@test "the redirection operand is not field split: one file named 'x y', or an ambiguous-redirect error in bash outside POSIX mode" {
  split='exec 2>/dev/null; cd "$1" || exit 2; f="x y"; echo hi >$f; ls | tr "\n" "|"'
  case $(lab_shell_family) in
    bash)
      # outside POSIX mode bash splits the operand and refuses a result of two words
      run_lab_c "set +o posix; $split" lab "$WORK"
      [ "$status" -eq 0 ]
      [ "$output" = '' ]
      rm -f "$WORK/x y"
      run_lab_c "set -o posix; $split" lab "$WORK"
      [ "$status" -eq 0 ]
      [ "$output" = 'x y|' ]
      ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      run_lab_c "$split" lab "$WORK"
      [ "$status" -eq 0 ]
      [ "$output" = 'x y|' ]
      ;;
    *) false ;;
  esac
}

@test "a redirection error on a utility does not exit the shell, on a special built-in it does" {
  code='exec 2>/dev/null
echo X >/nonexistent-dir/y; echo "after-utility=$?"
{ echo in; } >/nonexistent-dir/z; echo "after-compound=$?"
: >/nonexistent-dir/w; echo after-special'
  case $(lab_shell_family) in
    bash)
      # outside POSIX mode bash keeps going, in POSIX mode it exits as 2.8.1 requires
      run_lab_c "set +o posix; $code"
      [ "$status" -eq 0 ]
      [ "${lines[2]}" = after-special ]
      run_lab_c "set -o posix; $code"
      [ "$status" -ne 0 ]
      [ "${#lines[@]}" -eq 2 ]
      ;;
    zsh)
      run_lab_c "$code"
      [ "$status" -eq 0 ]
      [ "${lines[2]}" = after-special ]
      ;;
    yash)
      # yash keeps going in its default mode and exits only under posixlycorrect
      run_lab_c "$code"
      [ "$status" -eq 0 ]
      [ "${lines[2]}" = after-special ]
      run_lab_c "set -o posixlycorrect; $code"
      [ "$status" -ne 0 ]
      [ "${#lines[@]}" -eq 2 ]
      ;;
    zsh-sh | dash | ksh93 | mksh | busybox | posh)
      run_lab_c "$code"
      [ "$status" -ne 0 ]
      [ "${#lines[@]}" -eq 2 ]
      ;;
    *) false ;;
  esac
  # the status of a failed utility redirection is nonzero (1 in most shells, 2 in dash)
  [ "${lines[0]}" = 'after-utility=1' ] || [ "${lines[0]}" = 'after-utility=2' ]
  [ "${lines[1]}" = 'after-compound=1' ] || [ "${lines[1]}" = 'after-compound=2' ]
}

@test "redirections run after the words of the command are expanded" {
  run_lab_c 'cd "$1" || exit 2; unset i; echo $((i = 7)) >f$i; ls | tr "\n" "|"' lab "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = 'f7|' ]
}

@test "2>&\$n expands n before duplicating, so a variable can name the descriptor" {
  run_lab_c 'both() { echo out; echo err >&2; }; n=1; cap=$(both 2>&$n >/dev/null); echo "<$cap>"'
  [ "$status" -eq 0 ]
  [ "$output" = '<err>' ]
}

@test "&> sends both streams to a file only in shells that implement it; elsewhere it is & followed by >" {
  run_lab_c 'cd "$1" || exit 2; both() { echo out; echo err >&2; }
eval "both &>f1"; wait
printf "%s" "$(tr "\n" , <f1)"' lab "$WORK"
  family=$(lab_shell_family)
  # ksh93u+m 1.0.10 implements &>; ksh93u+ 2012 does not
  if [ "$family" = ksh93 ]; then
    case $(lab_shell_version) in
      *93u+m*) family=ksh93-with-amp ;;
      *) ;;
    esac
  fi
  case $family in
    bash | zsh | zsh-sh | mksh | busybox | ksh93-with-amp)
      [ "$status" -eq 0 ]
      [ "$output" = 'out,err,' ]
      ;;
    dash | ksh93 | yash | posh)
      # "both &" runs in the background on the original streams; ">f1" only creates an empty file
      [ "$status" -eq 0 ]
      [[ $output == *out* ]]
      [[ $output == *err* ]]
      [[ $output != *"out,err,"* ]]
      ;;
    *) false ;;
  esac
}

@test "a pipeline with a file redirection on its left stage: native zsh MULTIOS also feeds the pipe" {
  run_lab_c 'cd "$1" || exit 2; both() { echo out; echo err >&2; }; both >f9 2>&1 | wc -l | tr -d " "' lab "$WORK"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = 2 ] ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ "$output" = 0 ] ;;
    *) false ;;
  esac
}

@test "<<- strips leading tabs from the input lines but not tabs that come from an expansion" {
  printf '%s\n' 't=$(printf "\t")' 'cat <<-EOT' >"$WORK/hd.sh"
  printf '\t\tstripped\n\t${t}kept\n\tEOT\n' >>"$WORK/hd.sh"
  run_lab "$WORK/hd.sh"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = stripped ]
  [ "${lines[1]}" = "$(printf '\tkept')" ]
}

@test "a here-document delimiter is matched literally, so an expansion in the delimiter line does not end it" {
  printf '%s\n' 't=EOT' 'cat <<EOT' 'one' '${t}' 'EOT' >"$WORK/hd2.sh"
  run_lab "$WORK/hd2.sh"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = one ]
  [ "${lines[1]}" = EOT ]
}

@test "pathname expansion of a redirection operand: POSIX forbids it in a non-interactive shell, bash outside POSIX mode and native zsh do it" {
  code='exec 2>/dev/null; cd "$1" || exit 2; echo data >a.txt; echo data >b.txt; : >*.txt
a=$(wc -c <a.txt | tr -d " "); b=$(wc -c <b.txt | tr -d " "); f=$(LC_ALL=C ls | tr "\n" "|")
echo "a=$a b=$b files=$f"'
  case $(lab_shell_family) in
    bash)
      # two matches: bash refuses ("ambiguous redirect") and truncates nothing
      run_lab_c "set +o posix; $code" lab "$WORK"
      [ "$output" = 'a=5 b=5 files=a.txt|b.txt|' ]
      # POSIX mode: no expansion, so a file literally named "*.txt" is created
      rm -f "$WORK"/*.txt
      run_lab_c "set -o posix; $code" lab "$WORK"
      [ "$output" = 'a=5 b=5 files=*.txt|a.txt|b.txt|' ]
      # one match outside POSIX mode: bash expands it and truncates that file
      rm -f "$WORK"/*.txt
      run_lab_c 'set +o posix; exec 2>/dev/null; cd "$1" || exit 2; echo data >only.txt; : >*.txt; wc -c <only.txt | tr -d " "' lab "$WORK"
      [ "$output" = 0 ]
      ;;
    zsh)
      # MULTIOS applies filename generation to the operand: every match is truncated
      run_lab_c "$code" lab "$WORK"
      [ "$output" = 'a=0 b=0 files=a.txt|b.txt|' ]
      ;;
    zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      run_lab_c "$code" lab "$WORK"
      [ "$output" = 'a=5 b=5 files=*.txt|a.txt|b.txt|' ]
      ;;
    *) false ;;
  esac
}

@test "the shell truncates the output file before the command starts, so sort f >f empties f" {
  printf 'b\na\n' >"$WORK/f"
  run_lab_c 'cd "$1" || exit 2; sort f >f; wc -c <f | tr -d " "' lab "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
}

@test "two redirections of one file make two open file descriptions with separate offsets, so the second write overwrites the first" {
  run_lab_c 'cd "$1" || exit 2; { echo out; echo err >&2; } >f 2>f; cat f' lab "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = err ]
}

@test "2>&1 shares one open file description, so both writes append in order" {
  run_lab_c 'cd "$1" || exit 2; { echo out; echo err >&2; } >f 2>&1; cat f' lab "$WORK"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = out ]
  [ "${lines[1]}" = err ]
}
