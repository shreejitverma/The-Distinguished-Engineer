#!/usr/bin/env bats
# Tests for the rc-and-es lab: the Bourne-shell behaviors that rc and es were designed to remove.

setup() {
  load ../lib/lab
  DIR=$BATS_TEST_DIRNAME
  export TMPDIR=$BATS_TEST_TMPDIR
}

# expected_backslashes DEPTH: backslashes in the backquote form nested DEPTH deep.
# Each inner backquote at level j (3 or deeper) needs 2^(j-2)-1 backslashes, and there are two per level.
expected_backslashes() {
  local depth=$1 level total=0
  for ((level = 3; level <= depth; level++)); do
    total=$((total + 2 * ((1 << (level - 2)) - 1)))
  done
  printf '%s' "$total"
}

@test "rescan split: an unquoted \$* or \$@ re-splits values, a quoted one does not (native zsh never splits)" {
  run_lab "$DIR/rescan.sh" split
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = "star=3 qstar=1 at=3 qat=3" ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = "star=5 qstar=1 at=5 qat=3" ] ;;
    *) false ;;
  esac
}

@test "rescan glob: an unquoted value is matched against file names (native zsh does not)" {
  run_lab "$DIR/rescan.sh" glob
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = "unquoted=1:*.txt quoted=*.txt" ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = "unquoted=2:a.txt b.txt quoted=*.txt" ] ;;
    *) false ;;
  esac
}

@test "rescan empty: an empty string and an unset variable are the same nothing when unquoted, one argument when quoted" {
  run_lab "$DIR/rescan.sh" empty
  [ "$status" -eq 0 ]
  [ "$output" = "empty-unquoted=0 empty-quoted=1 unset-unquoted=0 unset-quoted=1" ]
}

@test "rescan eval: a plain expansion does not re-read a dollar sign in the value, eval does" {
  run_lab "$DIR/rescan.sh" eval
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the dollar sign is literal output
  [ "$output" = 'plain=Howdy, $y evaled=Howdy, Doody' ]
}

@test "rescan ifsenv: the shell resets IFS at startup, except posh, which inherits it" {
  lab_shell_words
  run_lab "$DIR/rescan.sh" ifsenv "${LAB_SHELL_WORDS[@]}"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh) [ "$output" = "fields=2" ] ;;
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93 | dash) [ "$output" = "fields=1" ] ;;
    *) false ;;
  esac
}

@test "nesting bt: backslashes needed for nested backquotes grow as 2^(depth-2)-1 per inner backquote" {
  local depth want
  for depth in 1 2 3 4 5 6; do
    want=$(expected_backslashes "$depth")
    run_lab "$DIR/nesting.sh" bt "$depth"
    [ "$status" -eq 0 ]
    [ "$output" = "depth=$depth backslashes=$want result=x" ]
  done
  # the series itself: 0 0 2 8 22 52, so depth 6 needs 52 backslashes where depth 2 needs none
  want=$(expected_backslashes 6)
  [ "$want" -eq 52 ]
}

@test "nesting dollar: the dollar-parenthesis form nests with no backslashes at any depth" {
  local depth
  for depth in 1 2 3 4 5 6; do
    run_lab "$DIR/nesting.sh" dollar "$depth"
    [ "$status" -eq 0 ]
    [ "$output" = "depth=$depth backslashes=0 result=x" ]
  done
}

@test "nesting quote: each level of single-quoting a string with one quote roughly triples its quotes, and eval undoes it" {
  local want='' level bytes=4 quotes=1
  for level in 0 1 2 3 4; do
    want+="level=$level bytes=$bytes quotes=$quotes"$'\n'
    bytes=$((bytes + 3 * quotes + 2))
    quotes=$((3 * quotes + 2))
  done
  want+="roundtrip=it's"
  run_lab "$DIR/nesting.sh" quote 4
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
  # level 4 is 5 quotes tripled four times plus wrappers: 161 quotes where level 0 had 1, and 240 bytes where it had 4
  [[ $output == *"level=4 bytes=240 quotes=161"* ]]
}

@test "scope leak: a function assignment is global, there is no let" {
  run_lab "$DIR/scope.sh" leak
  [ "$status" -eq 0 ]
  [ "$output" = "x=inner" ]
}

@test "scope posparams: the positional parameters are saved and restored around a function call, like rc's \$*" {
  run_lab "$DIR/scope.sh" posparams
  [ "$status" -eq 0 ]
  [ "$output" = $'in=changed\nafter=orig1 orig2' ]
}

@test "scope override: a function shadows a regular built-in and command gets past it" {
  run_lab "$DIR/scope.sh" override
  [ "$status" -eq 0 ]
  [ "$output" = "function=spoof bypass=directory" ]
}

@test "every probe script rejects an unknown mode with status 2" {
  local script
  for script in rescan.sh nesting.sh scope.sh; do
    run_lab "$DIR/$script" bogus 1
    [ "$status" -eq 2 ]
    [[ $output == *"unknown mode: bogus"* ]]
  done
}
