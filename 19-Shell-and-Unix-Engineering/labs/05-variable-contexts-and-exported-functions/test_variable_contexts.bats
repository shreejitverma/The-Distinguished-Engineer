#!/usr/bin/env bats
# Tests for shell function variable scope (dynamic scoping, temporary environments) and for bash exported functions.

setup() {
  load ../lib/lab
  SCOPE="$BATS_TEST_DIRNAME/scope_probe.sh"
  FNENV="$BATS_TEST_DIRNAME/fn_env.sh"
  FAMILY=$(lab_shell_family)
  if [ "$FAMILY" = bash ]; then
    run_lab_c 'if [ -o posix ]; then echo posix; else echo default; fi'
    [ "$status" -eq 0 ]
    BASH_MODE=$output
  fi
}

# run_posix SCRIPT MODE: run a probe under the bash under test in its POSIX mode; bash only.
run_posix() {
  lab_shell_words
  run "${LAB_SHELL_WORDS[@]}" --posix "$@"
}

# bash_before_51: succeed when the bash under test is older than 5.1 (POSIX mode kept function prefix assignments before).
bash_before_51() {
  case $(lab_shell_version) in
    3.* | 4.* | 5.0.*) return 0 ;;
    *) return 1 ;;
  esac
}

# bash_before_43: succeed when the bash under test is older than 4.3 (make_local_variable does not mark a valueless local invisible).
bash_before_43() {
  case $(lab_shell_version) in
    3.* | 4.0.* | 4.1.* | 4.2.*) return 0 ;;
    *) return 1 ;;
  esac
}

@test "a callee sees and changes the caller's local variable, and the global is untouched" {
  run_lab "$SCOPE" dynamic
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "g-sees=f-local f-after=changed-by-g" ]
  [ "${lines[1]}" = "global-after=global" ]
}

@test "local with no value: bash and ksh93 unset it, dash keeps the outer value, zsh makes it empty" {
  run_lab "$SCOPE" bare-local
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "global-after=outer" ]
  case $(lab_shell_family) in
    bash | zsh-sh | ksh93 | yash | busybox | mksh | posh) [ "${lines[0]}" = "inner=UNSET" ] ;;
    dash) [ "${lines[0]}" = "inner=outer" ] ;;
    zsh) [ "${lines[0]}" = "inner=" ] ;;
    *) false ;;
  esac
}

@test "a callee that unsets the caller's local: bash reveals the global, dash zsh and ksh93 keep it unset" {
  run_lab "$SCOPE" unset-callee
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "global=glob2" ]
  case $(lab_shell_family) in
    bash) [ "${lines[0]}" = "f-after=glob2" ] ;;
    dash | zsh | zsh-sh | ksh93 | busybox | posh) [ "${lines[0]}" = "f-after=UNSET" ] ;;
    yash | mksh) [ "${lines[0]}" = "f-after=glob2" ] ;;
    *) false ;;
  esac
}

@test "reassigning a local after unset can create a global in mksh and yash" {
  run_lab "$SCOPE" unset-same
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "in=2" ]
  case $FAMILY in
    mksh | yash) [ "${lines[1]}" = "out=2" ] ;;
    bash | dash | zsh | zsh-sh | ksh93 | busybox | posh) [ "${lines[1]}" = "out=UNSET" ] ;;
    *) false ;;
  esac
}

@test "an assignment prefix on a function call is visible inside and, in most shells, gone afterwards" {
  run_lab "$SCOPE" tempenv
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      if [ "$BASH_MODE" = posix ] && bash_before_51; then
        [ "${lines[0]}" = "inside=temp after=inner" ]
      else
        [ "${lines[0]}" = "inside=temp after=orig" ]
      fi
      ;;
    dash | zsh | busybox | mksh | posh) [ "${lines[0]}" = "inside=temp after=orig" ] ;;
    zsh-sh | ksh93 | yash) [ "${lines[0]}" = "inside=temp after=inner" ] ;;
    *) false ;;
  esac
  if [ "$FAMILY" = bash ]; then
    run_posix "$SCOPE" tempenv
    [ "$status" -eq 0 ]
    if bash_before_51; then
      [ "${lines[0]}" = "inside=temp after=inner" ]
    else
      [ "${lines[0]}" = "inside=temp after=orig" ]
    fi
  fi
}

@test "an assignment prefix on a special built-in persists in POSIX shells and not in bash default mode" {
  run_lab "$SCOPE" special
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash)
      case $BASH_MODE in
        default) [ "${lines[0]}" = "Q=UNSET" ] ;;
        posix) [ "${lines[0]}" = "Q=1" ] ;;
        *) false ;;
      esac
      ;;
    zsh) [ "${lines[0]}" = "Q=UNSET" ] ;;
    dash | zsh-sh | ksh93 | yash | busybox | mksh | posh) [ "${lines[0]}" = "Q=1" ] ;;
    *) false ;;
  esac
  if [ "$FAMILY" = bash ]; then
    run_posix "$SCOPE" special
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "Q=1" ]
  fi
}

@test "a valueless local shadowing an exported global leaks the global to children in bash 4.3 and later" {
  run_lab "$SCOPE" leak
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      if bash_before_43; then
        [ "${lines[0]}" = "shell=UNSET child=NONE" ]
      else
        [ "${lines[0]}" = "shell=UNSET child=global-exported" ]
      fi
      ;;
    dash) [ "${lines[0]}" = "shell=global-exported child=global-exported" ] ;;
    zsh) [ "${lines[0]}" = "shell= child=NONE" ] ;;
    zsh-sh | ksh93 | busybox) [ "${lines[0]}" = "shell=UNSET child=NONE" ] ;;
    yash | mksh | posh) [ "${lines[0]}" = "shell=UNSET child=global-exported" ] ;;
    *) false ;;
  esac
}

@test "only bash encodes an exported function, as BASH_FUNC_name%% with the plain name left unset" {
  run_lab "$FNENV" encode
  case $(lab_shell_family) in
    bash)
      [ "$status" -eq 0 ]
      [ "${lines[0]}" = "export-status=0" ]
      [ "${lines[1]}" = 'first-line=[() {  echo "hi from hello"]' ]
      [ "${lines[2]}" = "plain-name=NONE" ]
      ;;
    dash)
      [ "${lines[0]}" = "export-status=2" ]
      [ "${lines[1]}" = "first-line=[NONE]" ]
      ;;
    zsh)
      [ "${lines[0]}" = "export-status=127" ]
      [ "${lines[1]}" = "first-line=[NONE]" ]
      ;;
    zsh-sh)
      [ "${lines[0]}" = "export-status=1" ]
      [ "${lines[1]}" = "first-line=[NONE]" ]
      ;;
    ksh93 | yash | busybox)
      [ "${lines[0]}" = "export-status=2" ]
      [ "${lines[1]}" = "first-line=[NONE]" ]
      ;;
    mksh | posh)
      [ "${lines[0]}" = "export-status=1" ]
      [ "${lines[1]}" = "first-line=[NONE]" ]
      ;;
    *) false ;;
  esac
}

@test "an exported function travels as reprinted text without comments, and export -nf removes it" {
  run_lab "$FNENV" comments
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "comment=dropped" ]
  case $(lab_shell_family) in
    bash) [ "${lines[1]}" = "reprinted=yes" ] ;;
    dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh) [ "${lines[1]}" = "reprinted=no" ] ;;
    *) false ;;
  esac
  run_lab "$FNENV" unexport
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash) [ "${lines[0]}" = "before=exported" ] ;;
    dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh) [ "${lines[0]}" = "before=NONE" ] ;;
    *) false ;;
  esac
  [ "${lines[1]}" = "after=NONE" ]
}

@test "a child bash imports a function exported by bash, cannot import one from another shell, and bash -p ignores it" {
  run_lab "$FNENV" import
  [ "$status" -eq 0 ]
  run_lab "$FNENV" privileged
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "privileged=ignored" ]
  run_lab "$FNENV" import
  case $(lab_shell_family) in
    bash) [ "${lines[0]}" = "child-status=0 child-out=[hi from hello]" ] ;;
    dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh) [[ "${lines[0]}" == "child-status=127 child-out=["*"hello: command not found]" ]] ;;
    *) false ;;
  esac
}

@test "a command appended after a function definition in BASH_FUNC_x%% is rejected as a whole" {
  run_lab "$FNENV" inject
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "injected=blocked" ]
  [ "${lines[1]}" = "function=undefined" ]
  [ "${lines[2]}" = "child=ran" ]
}

@test "the pre-2014 name=() encoding is not imported" {
  run_lab "$FNENV" oldstyle
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "oldstyle=ignored" ]
}

@test "in POSIX mode bash refuses an imported function whose name is not an identifier" {
  run_lab "$FNENV" posixname
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      [ "${lines[0]}" = "default-mode=imported" ]
      [ "${lines[1]}" = "posix-mode=refused" ]
      ;;
    dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh)
      [ "${lines[0]}" = "exporter=not-bash" ]
      ;;
    *) false ;;
  esac
}

@test "localvar_inherit and localvar_unset exist from bash 5.0 and nowhere else in the matrix" {
  run_lab_c 'shopt -s localvar_inherit'
  inherit_status=$status
  run_lab_c 'shopt -s localvar_unset'
  unset_status=$status
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.* | 4.*)
          [ "$inherit_status" -ne 0 ]
          [ "$unset_status" -ne 0 ]
          ;;
        *)
          [ "$inherit_status" -eq 0 ]
          [ "$unset_status" -eq 0 ]
          # shellcheck disable=SC2016 # the expansions belong to the shell under test
          run_lab_c 'shopt -s localvar_inherit; y=outer; g() { local y; echo "y=${y-UNSET}"; }; g'
          [ "$output" = "y=outer" ]
          # shellcheck disable=SC2016 # the expansions belong to the shell under test
          run_lab_c 'shopt -s localvar_unset; c() { unset x; }; f() { local x=floc; c; echo "f-after=${x-UNSET}"; }; x=glob2; f'
          [ "$output" = "f-after=UNSET" ]
          ;;
      esac
      ;;
    dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh)
      [ "$inherit_status" -ne 0 ]
      [ "$unset_status" -ne 0 ]
      ;;
    *) false ;;
  esac
}
