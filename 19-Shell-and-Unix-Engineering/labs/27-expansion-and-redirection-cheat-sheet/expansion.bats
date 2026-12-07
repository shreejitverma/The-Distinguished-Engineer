#!/usr/bin/env bats
# Tests for the word-expansion half of the cheat sheet (POSIX.1-2024 XCU 2.6).
# shellcheck disable=SC2016 # the code strings belong to the shell under test

setup() {
  load ../lib/lab
  LEDGER="$BATS_TEST_DIRNAME/expansion-ledger.sh"
  mkdir "$BATS_TEST_TMPDIR/work"
  WORK="$BATS_TEST_TMPDIR/work"
}

@test "the expansion ledger shows split, glob, quote removal and the default-value table" {
  run_lab "$LEDGER" "$WORK"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh)
      # native zsh neither splits nor globs the result of an unquoted parameter expansion
      [ "${lines[0]}" = 'unquoted: 1 args: < x  *.txt  ~ $HOME "q" >' ]
      [ "${lines[2]}" = 'empty-unquoted: 0 args:' ]
      ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      # field splitting makes x, *.txt (which globs to a.txt and b.txt), ~, $HOME and "q"
      [ "${lines[0]}" = 'unquoted: 6 args: <x> <a.txt> <b.txt> <~> <$HOME> <"q">' ]
      [ "${lines[2]}" = 'empty-unquoted: 0 args:' ]
      ;;
    *) false ;;
  esac
  [ "${lines[1]}" = 'quoted: 1 args: < x  *.txt  ~ $HOME "q" >' ]
  [ "${lines[3]}" = 'empty-quoted: 1 args: <>' ]
  [ "${lines[4]}" = 'cmdsub: <a///b>' ]
  [ "${lines[5]}" = 'defaults: u:-<D> u-<D> d:-<D> d-<> d:+<> d+<P> u+<>' ]
  [ "${lines[6]}" = 'arith: 3 14' ]
}

@test "the result of an expansion is not scanned for further expansions" {
  run_lab_c 'v='\''$HOME $(echo hi) $((1+1))'\''; set -- $v; echo "$1|$2|$3"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = '$HOME $(echo hi) $((1+1))||' ] ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      [ "$output" = '$HOME|$(echo|hi)' ]
      ;;
    *) false ;;
  esac
}

@test "quote characters inside a variable value survive: quote removal ran before the value existed" {
  run_lab_c 'v='\''"a b"'\''; set -- $v; echo "$#:$1"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = '1:"a b"' ] ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ "$output" = '2:"a' ] ;;
    *) false ;;
  esac
}

@test "a pattern that matches nothing is left unchanged, except in native zsh where it is an error" {
  run_lab_c 'cd "$1" || exit 2; set -- nomatch*; echo "$#:$1"' lab "$WORK"
  case $(lab_shell_family) in
    zsh)
      [ "$status" -ne 0 ]
      [[ $output == *"no matches found"* ]]
      ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      [ "$status" -eq 0 ]
      [ "$output" = '1:nomatch*' ]
      ;;
    *) false ;;
  esac
}

@test "set -f turns off pathname expansion, except that native zsh needs set -o noglob" {
  : >"$WORK/a.txt"
  : >"$WORK/b.txt"
  run_lab_c 'cd "$1" || exit 2; set -f; set -- *.txt; echo "$#:$1"; set +f; set -- *.txt; echo "$#:$1"' lab "$WORK"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = '2:a.txt' ]
  case $(lab_shell_family) in
    zsh)
      # in native zsh -f means NO_RCS, so globbing stays on
      [ "${lines[0]}" = '2:a.txt' ]
      run_lab_c 'cd "$1" || exit 2; set -o noglob; set -- *.txt; echo "$#:$1"' lab "$WORK"
      [ "$status" -eq 0 ]
      [ "$output" = '1:*.txt' ]
      ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ "${lines[0]}" = '1:*.txt' ] ;;
    *) false ;;
  esac
}

@test "a null IFS stops splitting but an empty unquoted expansion still vanishes" {
  run_lab_c 'IFS=; v="a b"; set -- $v; echo "$#"; e=; set -- $e; echo "$#"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 1 ]
  [ "${lines[1]}" = 0 ]
}

@test "a trailing non-whitespace IFS delimiter terminates the last field (POSIX 2.6.5), zsh adds an empty one" {
  run_lab_c 'IFS=:
for v in :a::b: a:b: :; do
  set -- $v
  printf "%d:" "$#"
  printf "<%s>" "$@"
  printf "\n"
done'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh)
      # native zsh does not split unquoted parameters at all
      [ "${lines[0]}" = '1:<:a::b:>' ]
      [ "${lines[1]}" = '1:<a:b:>' ]
      [ "${lines[2]}" = '1:<:>' ]
      ;;
    zsh-sh)
      [ "${lines[0]}" = '5:<><a><><b><>' ]
      [ "${lines[1]}" = '3:<a><b><>' ]
      [ "${lines[2]}" = '2:<><>' ]
      ;;
    bash | dash | ksh93 | mksh | yash | busybox)
      [ "${lines[0]}" = '4:<><a><><b>' ]
      [ "${lines[1]}" = '2:<a><b>' ]
      [ "${lines[2]}" = '1:<>' ]
      ;;
    # posh 0.14.1 gives one field too few for a value made only of delimiters: ":" splits into none
    # (and "::" into one), while mixed values follow POSIX (measured in the Debian matrix image).
    posh)
      [ "${lines[0]}" = '4:<><a><><b>' ]
      [ "${lines[1]}" = '2:<a><b>' ]
      [ "${lines[2]}" = '0:<>' ]
      ;;
    *) false ;;
  esac
}

@test "arithmetic results are field split like any other unquoted expansion" {
  run_lab_c 'IFS=0; set -- $((10 + 0)); echo "$1"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    # zsh never splits an arithmetic result; posh 0.14.1 does not either
    zsh | zsh-sh | posh) [ "$output" = 10 ] ;;
    bash | dash | ksh93 | mksh | yash | busybox) [ "$output" = 1 ] ;;
    *) false ;;
  esac
}

@test "command substitution strips every trailing newline and keeps interior ones" {
  run_lab_c 'n=$(printf "a\n\nb\n\n\n"); printf "%s" "$n" | tr "\n" /'
  [ "$status" -eq 0 ]
  [ "$output" = 'a//b' ]
}

@test "a value of a variable gets no tilde expansion, a literal leading tilde does" {
  HOME=/lab-home run_lab_c 'v="~"; set -- ~/x ~ "~" $v; echo "$1|$2|$3|$4"'
  [ "$status" -eq 0 ]
  [ "$output" = '/lab-home/x|/lab-home|~|~' ]
}

@test "an assignment value is not field split" {
  run_lab_c 'v="a  b"; x=$v; printf "%s" "$x"'
  [ "$status" -eq 0 ]
  [ "$output" = 'a  b' ]
}

@test "export x=\$v keeps assignment context, except in posh which splits it" {
  run_lab_c 'v="a b"; export x=$v; printf "%s" "$x"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh) [ "$output" = a ] ;;
    bash | zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox) [ "$output" = 'a b' ] ;;
    *) false ;;
  esac
}

@test "quoting a character inside a trim pattern makes it literal" {
  # POSIX 2.6.2: ${x%%"*"} removes a literal asterisk, ${x%%*} removes everything
  run_lab_c 'x="ab*"; a=${x%%"*"}; b=${x%%*}; printf "<%s><%s>" "$a" "$b"'
  [ "$status" -eq 0 ]
  [ "$output" = '<ab><>' ]
}

@test "a null value is not the same as unset in the colon-less forms" {
  run_lab_c 'unset u; d=; printf "<%s><%s>" "${d-D}" "${u-D}"'
  [ "$status" -eq 0 ]
  [ "$output" = '<><D>' ]
}
