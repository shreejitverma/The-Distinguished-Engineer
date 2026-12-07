#!/usr/bin/env bats
# Tests for Zsh parameter expansion flags: syntax acceptance, ordering rules,
# in-process transformation pipeline, and portability divergences across shells.
# shellcheck disable=SC2016 # code strings belong to the shell under test

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  FAMILY=$(lab_shell_family)
}

@test "pipeline.sh runs in-process in zsh and fails cleanly in other shells" {
  run_lab "$LAB_DIR/pipeline.sh"
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      expected="0002:GAMMA:'wild*card'
0005:BETA:plain
0010:ALPHA:'needs quoting'"
      [ "$output" = "$expected" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -eq 2 ]
      ;;
    *) false ;;
  esac
}

@test "badflag.sh: a bad flag inside eval may abort the script depending on shell and mode" {
  aborts_bash=no
  if [ "$FAMILY" = bash ]; then
    run_lab_c 'if [ -o posix ]; then echo posix; else echo default; fi'
    [ "$status" -eq 0 ]
    version=$(lab_shell_version)
    case $output:$version in
      posix:4.[4-9]* | posix:5.*) aborts_bash=yes ;;
      *) ;;
    esac
  fi

  run_lab "$LAB_DIR/badflag.sh"
  if [ "$aborts_bash" = yes ]; then
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    return
  fi
  case $FAMILY in
    zsh | zsh-sh | bash)
      [ "$status" -eq 0 ]
      [ "$output" = "after status=1" ]
      ;;
    ksh93)
      [ "$status" -eq 0 ]
      [ "$output" = "after status=3" ]
      ;;
    dash | busybox | yash)
      [ "$status" -eq 2 ]
      [ -z "$output" ]
      ;;
    mksh | posh)
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      ;;
    *) false ;;
  esac
}

@test "case modification flags (U) and (L) transform strings in zsh only" {
  run_lab_c 'x="Hello World"; eval '\''printf "%s|%s\n" "${(U)x}" "${(L)x}"'\'''
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "HELLO WORLD|hello world" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "splitting flag (s) and joining flag (j) manipulate arrays in zsh only" {
  run_lab_c 'str="a:b:c"; eval '\''setopt localoptions noksharrays noshwordsplit; arr=("${(@s.:.)str}"); printf "%s\n" "${(j.-.)arr}"'\'''
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "a-b-c" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "double-quoted array uniqueness requires (@) flag due to Rule 5 vs Rule 18 ordering" {
  run_lab_c 'eval '\''setopt localoptions noksharrays noshwordsplit; arr=(b a b c); printf "<%s>" "${(u)arr}"; printf " "; printf "<%s>" "${(@u)arr}"'\'''
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "<b a b c> <b><a><c>" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "lexical splitting with (z) parses shell words respecting quotes" {
  run_lab_c 'cmd="cmd '\''arg with space'\'' unquoted"; eval '\''setopt localoptions noksharrays noshwordsplit; words=("${(@z)cmd}"); printf "<%s>" "${(@)words}"'\'''
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "<cmd><'arg with space'><unquoted>" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "quoting flags (q) and (q-) apply backslash or minimal single quotes" {
  run_lab_c 's="foo bar"; eval '\''printf "%s|%s\n" "${(q)s}" "${(q-)s}"'\'''
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "foo\\ bar|'foo bar'" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "indirect parameter expansion with (P) resolves variable names" {
  run_lab_c 'target="success"; ref="target"; eval '\''printf "%s\n" "${(P)ref}"'\'''
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "success" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "pattern match flags (S), (M), (B), and (N) inspect matched substrings" {
  run_lab_c 'text="which switch is the right switch for Ipswich?"; eval '\''printf "%s|%s|%s\n" "${(SMI:2:)text#w*ch}" "${(SBI:2:)text#w*ch}" "${(SNI:2:)text#w*ch}"'\'''
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "witch|8|5" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "padding flag (l) evaluates arithmetic expressions for field width" {
  run_lab_c 'x="pad"; eval '\''printf "[%s]\n" "${(l:2+4::*:)x}"'\'''
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "[***pad]" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "association flags (k) and (v) and word-count flags (w) and (W) behave as documented" {
  run_lab_c 'eval '\''setopt localoptions noksharrays noshwordsplit; typeset -A h; h=(a 1 b 2); s="one two  three"; printf "<%s>" "${(@ok)h}" "${(@ov)h}" "${(w)#s}" "${(W)#s}"'\'''
  case $FAMILY in
    zsh | zsh-sh)
      [ "$status" -eq 0 ]
      [ "$output" = "<a><b><1><2><3><4>" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "$status" -ne 0 ]
      ;;
    *) false ;;
  esac
}
