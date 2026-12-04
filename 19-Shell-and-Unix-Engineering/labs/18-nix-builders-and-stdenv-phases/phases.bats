#!/usr/bin/env bats
# Tests for minigeneric.sh, a POSIX model of nixpkgs' stdenv generic builder.
# shellcheck disable=SC2030,SC2031 # each bats test runs in its own subshell, so its exports are meant to be local
# shellcheck disable=SC2312 # the sed filters read a printf of $output and cannot fail on their own

setup() {
  load ../lib/lab
  DEMO="$BATS_TEST_DIRNAME/demo.sh"
  LIB="$BATS_TEST_DIRNAME/minigeneric.sh"
  cd "$BATS_TEST_TMPDIR" || return 1
  export out="$BATS_TEST_TMPDIR/out"
}

@test "the default phase list runs in the documented order and skips checkPhase, installCheckPhase and distPhase" {
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  expected="Running phase: unpackPhase
default unpackPhase: sourceRoot=pkg-1.0
Running phase: patchPhase
default patchPhase
Running phase: configurePhase
default configurePhase
Running phase: buildPhase
default buildPhase
Running phase: installPhase
default installPhase
Running phase: fixupPhase
default fixupPhase"
  [ "$output" = "$expected" ]
}

@test "printPhases lists every default phase, one per line, in order" {
  export DEMO_PRINT_PHASES=1
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  expected="unpackPhase
patchPhase
configurePhase
buildPhase
checkPhase
installPhase
fixupPhase
installCheckPhase
distPhase"
  [ "$output" = "$expected" ]
}

@test "pre and post hooks given as text run around the default phase body" {
  export preBuild='echo pre-text'
  export postBuild='echo post-text'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  expected="Running phase: buildPhase
pre-text
default buildPhase
post-text"
  [ "$(printf '%s\n' "$output" | sed -n '/Running phase: buildPhase/,/post-text/p')" = "$expected" ]
}

@test "a hook function wins over text, and entries of the Hooks list run after the implicit hook" {
  export preBuildHooks='listed_one listed_two'
  export DEMO_PRELUDE='preBuild() { echo implicit-function; }; listed_one() { echo listed-1; }; listed_two() { echo listed-2; }'
  export preBuild='echo ignored-text'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  expected="implicit-function
listed-1
listed-2
default buildPhase"
  [ "$(printf '%s\n' "$output" | sed -n '/Running phase: buildPhase/{n;N;N;N;p;}')" = "$expected" ]
}

@test "the hook list name drops the Hook suffix only: fooHook reads fooHooks" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '. "$1"; fooHooks="a b"; a() { echo A; }; b() { echo B; }; runHook fooHook' sh "$LIB"
  [ "$status" -eq 0 ]
  [ "$output" = "A
B" ]
}

@test "overriding a phase without runHook silently drops the pre and post hooks" {
  export buildPhase='echo custom-build'
  export preBuild='echo pre-hook'
  export postBuild='echo post-hook'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  case $output in
    *custom-build*) ;;
    *) false ;;
  esac
  case $output in
    *pre-hook* | *post-hook* | *"default buildPhase"*) false ;;
    *) ;;
  esac
}

@test "an override that calls runHook keeps the pre and post hooks" {
  export buildPhase='runHook preBuild; echo custom-build; runHook postBuild'
  export preBuild='echo pre-hook'
  export postBuild='echo post-hook'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n '/Running phase: buildPhase/,/post-hook/p')" = "Running phase: buildPhase
pre-hook
custom-build
post-hook" ]
}

@test "the text of a phase variable wins over a function of the same name" {
  export buildPhase='echo from-variable'
  export DEMO_PRELUDE='buildPhase() { echo from-function; }'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  case $output in
    *from-variable*) ;;
    *) false ;;
  esac
  case $output in
    *from-function*) false ;;
    *) ;;
  esac
}

@test "a function overrides the phase when the variable is empty" {
  export DEMO_PRELUDE='buildPhase() { echo from-function; }'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  case $output in
    *from-function*) ;;
    *) false ;;
  esac
}

@test "dontBuild skips by being non-empty: the value 0 still skips and the empty string does not" {
  export dontBuild=0
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  case $output in
    *"Running phase: buildPhase"*) false ;;
    *) ;;
  esac
  export dontBuild=
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  case $output in
    *"Running phase: buildPhase"*) ;;
    *) false ;;
  esac
}

@test "checkPhase is off by default and doCheck=0 turns it on" {
  run_lab "$DEMO"
  case $output in
    *"Running phase: checkPhase"*) false ;;
    *) ;;
  esac
  export doCheck=0
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  case $output in
    *"Running phase: checkPhase"*) ;;
    *) false ;;
  esac
}

@test "a return in hook text leaves only the hook" {
  export preBuild='echo before-return; return 0; echo after-return'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  case $output in
    *before-return*"default buildPhase"*) ;;
    *) false ;;
  esac
  case $output in
    *after-return*) false ;;
    *) ;;
  esac
}

@test "phases after unpackPhase run inside sourceRoot, and dontUnpack leaves the directory alone" {
  # shellcheck disable=SC2016 # the builder expands PWD when it evaluates the phase
  export buildPhase='basename "$PWD"'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n '/Running phase: buildPhase/{n;p;}')" = pkg-1.0 ]
  export dontUnpack=1
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n '/Running phase: buildPhase/{n;p;}')" = "${BATS_TEST_TMPDIR##*/}" ]
}

@test "preBuildPhases and postPhases add phases at the documented positions" {
  export dontUnpack=1 dontPatch=1 dontConfigure=1 dontInstall=1 dontFixup=1
  export preBuildPhases='extraBefore'
  export postPhases='extraAfter'
  export extraBefore='echo EB'
  export extraAfter='echo EA'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  expected="Running phase: extraBefore
EB
Running phase: buildPhase
default buildPhase
Running phase: extraAfter
EA"
  [ "$output" = "$expected" ]
}

@test "setting phases replaces the list, and its elements are split on whitespace" {
  export phases='buildPhase  installPhase'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  expected="Running phase: buildPhase
default buildPhase
Running phase: installPhase
default installPhase"
  [ "$output" = "$expected" ]
}

@test "a phase name with a shell metacharacter is rejected instead of evaluated" {
  export phases='buildPhase;echo-pwned'
  run_lab "$DEMO"
  [ "$status" -ne 0 ]
  case $output in
    *"invalid phase name 'buildPhase;echo-pwned'"*) ;;
    *) false ;;
  esac
  [ ! -e "$BATS_TEST_TMPDIR/echo-pwned" ]
}

@test "buildCommand bypasses the phases entirely" {
  export buildCommand='echo only-this'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  [ "$output" = only-this ]
}

@test "a failing phase propagates its status and runs failureHook, not exitHook" {
  export buildPhase='echo about-to-fail; exit 3'
  export failureHook='echo failure-hook-ran'
  export exitHook='echo exit-hook-ran'
  run_lab "$DEMO"
  [ "$status" -eq 3 ]
  case $output in
    *about-to-fail*failure-hook-ran*) ;;
    *) false ;;
  esac
  case $output in
    *exit-hook-ran*) false ;;
    *) ;;
  esac
}

@test "a successful build runs exitHook last and not failureHook" {
  export exitHook='echo exit-hook-ran'
  export failureHook='echo failure-hook-ran'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | tail -n 1)" = exit-hook-ran ]
  case $output in
    *failure-hook-ran*) false ;;
    *) ;;
  esac
}

@test "set -e stops at the first failing command inside a phase text, except in posh" {
  export buildPhase='false; echo not-reached'
  run_lab "$DEMO"
  case $(lab_shell_family) in
    posh)
      # posh 0.14.1 does not apply set -e to the commands eval runs, so the build goes on to the end.
      [ "$status" -eq 0 ]
      [[ $output == *"not-reached"*"Running phase: fixupPhase"* ]]
      ;;
    *)
      [ "$status" -eq 1 ]
      case $output in
        *not-reached*) false ;;
        *) ;;
      esac
      ;;
  esac
}

# The original reads the phase text with bash's ${!curPhase:-$curPhase}; the model uses eval.
@test "indirect expansion with a leading bang is a bash feature, so the model uses eval" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'name=val; val=hello; eval "x=\${$name-}"; echo "$x"'
  [ "$status" -eq 0 ]
  [ "$output" = hello ]
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'name=val; val=hello; echo "${!name}"'
  case $(lab_shell_family) in
    bash) [ "$status" -eq 0 ] && [ "$output" = hello ] ;;
    dash | zsh | zsh-sh) [ "$status" -ne 0 ] ;;
    ksh93 | mksh)
      # ksh93 and mksh define ${!name} as the name of the variable, not its value (measured).
      [ "$status" -eq 0 ] && [ "$output" = name ]
      ;;
    yash | busybox | posh) [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
}

@test "pattern substitution with // is not in POSIX sh, and dash rejects it" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'v=aXbXc; echo "${v//X/-}"'
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93) [ "$status" -eq 0 ] && [ "$output" = "a-b-c" ] ;;
    dash) [ "$status" -ne 0 ] ;;
    mksh | yash | busybox) [ "$status" -eq 0 ] && [ "$output" = "a-b-c" ] ;;
    posh) [ "$status" -ne 0 ] ;;
    *) false ;;
  esac
}

@test "command -v prints just the name for a function or a built-in and a path for an external command" {
  # sed is a built-in in no shell of the matrix; cat is one in Alpine's mksh, so command -v prints its bare name there.
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'f() { :; }; printf "%s\n" "$(command -v f)" "$(command -v sed)" "$(command -v cat)"'
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = f ]
  case $(printf '%s\n' "$output" | sed -n 2p) in
    /*/sed) ;;
    *) false ;;
  esac
  # cat: a path, unless the shell has cat built in, as Alpine's mksh does and Debian's does not.
  cat_is=$(printf '%s\n' "$output" | sed -n 3p)
  cat_builtin=no
  if [ "$(lab_shell_family)" = mksh ]; then
    run_lab_c 'whence -v cat'
    [ "$status" -eq 0 ]
    if [ "$output" = "cat is a shell builtin" ]; then cat_builtin=yes; fi
  fi
  case $cat_builtin in
    yes) [ "$cat_is" = cat ] ;;
    *) [[ $cat_is == /*/cat ]] ;;
  esac
}

@test "the model library works unchanged under the shell under test" {
  export phases='buildPhase'
  run_lab "$DEMO"
  [ "$status" -eq 0 ]
  [ "$output" = "Running phase: buildPhase
default buildPhase" ]
}
