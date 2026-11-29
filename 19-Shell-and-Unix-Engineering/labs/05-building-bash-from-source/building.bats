#!/usr/bin/env bats
# Tests for the miniature build pipeline: configure-style probing, .def table generation,
# the CC_FOR_BUILD build-tool pattern, and the build identity a shell reports.

# shellcheck disable=SC2030,SC2031 # each bats test runs in its own subshell by design, so exports stay local
setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  unset CC_FOR_BUILD
  REAL_CC=$(command -v "${CC:-cc}")
}

# make_wrapper NAME LOG: write a compiler wrapper that logs its arguments to LOG, then runs the real compiler.
make_wrapper() {
  {
    printf '#!/bin/sh\n'
    printf 'printf "%%s\\n" "$*" >>%s\n' "$2"
    printf 'exec %s "$@"\n' "$REAL_CC"
  } >"$BATS_TEST_TMPDIR/$1"
  chmod +x "$BATS_TEST_TMPDIR/$1"
}

# assert_count FILE PATTERN N: fail unless exactly N lines of FILE match PATTERN (a missing file counts as 0).
assert_count() {
  local n
  n=$(grep -c -- "$2" "$1" 2>/dev/null) || n=0
  [ "$n" -eq "$3" ]
}

@test "miniconf probes the compiler and writes config.h from the template" {
  out=$BATS_TEST_TMPDIR/conf
  run_lab "$LAB/miniconf.sh" "$out"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "checking getpid... yes" ]
  [ "${lines[1]}" = "checking no_such_function_xyz... no" ]
  [ "${lines[2]}" = "checking size of int... 4" ]
  [ "${lines[3]}" = "wrote $out/config.h" ]
  run cat "$out/config.h"
  [ "${lines[1]}" = "#define HAVE_GETPID 1" ]
  [ "${lines[2]}" = "/* #undef HAVE_NO_SUCH_FUNCTION_XYZ */" ]
  [ "${lines[3]}" = "#define SIZEOF_INT 4" ]
  # without -C nothing is cached, as with bash's configure
  [ ! -e "$out/config.cache" ]
}

@test "miniconf -C reuses cached answers and runs the compiler zero times" {
  out=$BATS_TEST_TMPDIR/conf
  make_wrapper cc-probe "$BATS_TEST_TMPDIR/probe.log"
  export CC=$BATS_TEST_TMPDIR/cc-probe
  run_lab "$LAB/miniconf.sh" -C "$out"
  [ "$status" -eq 0 ]
  assert_count "$BATS_TEST_TMPDIR/probe.log" conftest 3
  cp "$out/config.h" "$BATS_TEST_TMPDIR/first.h"
  run_lab "$LAB/miniconf.sh" -C "$out"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "checking getpid... cached" ]
  [ "${lines[1]}" = "checking no_such_function_xyz... cached" ]
  [ "${lines[2]}" = "checking size of int... cached" ]
  assert_count "$BATS_TEST_TMPDIR/probe.log" conftest 3
  cmp "$BATS_TEST_TMPDIR/first.h" "$out/config.h"
}

@test "genbuiltins keeps an entry only when its DEPENDS_ON feature is compiled in" {
  out=$BATS_TEST_TMPDIR/gen
  run_lab "$LAB/genbuiltins.sh" "$LAB/defs" "$out" ALIAS V9_ECHO
  [ "$status" -eq 0 ]
  run cat "$out/builtins.c"
  [[ "$output" == *'{ "alias", alias_builtin,'* ]]
  [[ "$output" == *'echo [-neE] [arg ...]'* ]]
  [[ "$output" != *'echo [-n] [arg ...]'* ]]
  run_lab "$LAB/genbuiltins.sh" "$LAB/defs" "$out"
  [ "$status" -eq 0 ]
  run cat "$out/builtins.c"
  [[ "$output" != *'"alias"'* ]]
  [[ "$output" != *'"unalias"'* ]]
  [[ "$output" == *'echo [-n] [arg ...]'* ]]
  [[ "$output" != *'echo [-neE] [arg ...]'* ]]
}

@test "genbuiltins marks the special built-ins, shares a function, and ends with a null entry" {
  out=$BATS_TEST_TMPDIR/gen
  run_lab "$LAB/genbuiltins.sh" "$LAB/defs" "$out" ALIAS V9_ECHO
  [ "$status" -eq 0 ]
  run grep -c SPECIAL_BUILTIN "$out/builtins.c"
  [ "$output" -eq 2 ]
  run grep -E '^  \{ "(:|eval)",' "$out/builtins.c"
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == *' colon_builtin,'* ]]
  [[ "${lines[0]}" == *'| SPECIAL_BUILTIN'* ]]
  [[ "${lines[1]}" == *'| SPECIAL_BUILTIN'* ]]
  # true is a regular built-in that shares colon_builtin
  run grep -E '^  \{ "true",' "$out/builtins.c"
  [[ "$output" == *' colon_builtin,'* ]]
  [[ "$output" != *SPECIAL_BUILTIN* ]]
  # the table ends with the null entry
  run tail -n 2 "$out/builtins.c"
  [ "${lines[0]}" = '  { (char *)0x0, (sh_builtin_func_t *)0x0, 0, (char *)0x0 }' ]
  [ "${lines[1]}" = '};' ]
}

@test "genbuiltins replaces a generated file only when its content changed" {
  out=$BATS_TEST_TMPDIR/gen
  run_lab "$LAB/genbuiltins.sh" "$LAB/defs" "$out" ALIAS V9_ECHO
  [ "${lines[0]}" = "updated builtext.h" ]
  [ "${lines[1]}" = "updated builtins.c" ]
  # age both files, then regenerate with the same inputs: neither may be touched
  touch -t 200001010000 "$out/builtext.h" "$out/builtins.c"
  touch -t 200001010001 "$BATS_TEST_TMPDIR/ref"
  run_lab "$LAB/genbuiltins.sh" "$LAB/defs" "$out" ALIAS V9_ECHO
  [ "${lines[0]}" = "unchanged builtext.h" ]
  [ "${lines[1]}" = "unchanged builtins.c" ]
  newer=$(find "$out" -name 'builtins.c' -newer "$BATS_TEST_TMPDIR/ref")
  [ -z "$newer" ]
  newer=$(find "$out" -name 'builtext.h' -newer "$BATS_TEST_TMPDIR/ref")
  [ -z "$newer" ]
  # dropping V9_ECHO changes only the table; both echo variants declare the same function
  run_lab "$LAB/genbuiltins.sh" "$LAB/defs" "$out" ALIAS
  [ "${lines[0]}" = "unchanged builtext.h" ]
  [ "${lines[1]}" = "updated builtins.c" ]
  newer=$(find "$out" -name 'builtext.h' -newer "$BATS_TEST_TMPDIR/ref")
  [ -z "$newer" ]
  newer=$(find "$out" -name 'builtins.c' -newer "$BATS_TEST_TMPDIR/ref")
  [ -n "$newer" ]
}

@test "crossgen compiles the generator with CC_FOR_BUILD and the target program with CC" {
  make_wrapper cc-build "$BATS_TEST_TMPDIR/build.log"
  make_wrapper cc-target "$BATS_TEST_TMPDIR/target.log"
  export CC=$BATS_TEST_TMPDIR/cc-target
  export CC_FOR_BUILD=$BATS_TEST_TMPDIR/cc-build
  run_lab "$LAB/crossgen.sh" "$BATS_TEST_TMPDIR/work" '(' a ' ' '"' '*'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "( CSHMETA CSHBRK" ]
  [ "${lines[1]}" = "a CWORD" ]
  [ "${lines[2]}" = "  CSHBRK" ]
  [ "${lines[3]}" = '" CQUOTE' ]
  [ "${lines[4]}" = "* CWORD" ]
  assert_count "$BATS_TEST_TMPDIR/build.log" 'gen\.c' 1
  assert_count "$BATS_TEST_TMPDIR/build.log" 'use\.c' 0
  assert_count "$BATS_TEST_TMPDIR/target.log" 'use\.c' 1
  assert_count "$BATS_TEST_TMPDIR/target.log" 'gen\.c' 0
}

@test "crossgen without CC_FOR_BUILD builds the generator with CC, like a native build" {
  make_wrapper cc-target "$BATS_TEST_TMPDIR/target.log"
  export CC=$BATS_TEST_TMPDIR/cc-target
  run_lab "$LAB/crossgen.sh" "$BATS_TEST_TMPDIR/work" ';'
  [ "$status" -eq 0 ]
  [ "$output" = "; CSHMETA CSHBRK" ]
  assert_count "$BATS_TEST_TMPDIR/target.log" 'gen\.c' 1
  assert_count "$BATS_TEST_TMPDIR/target.log" 'use\.c' 1
}

@test "the shell under test reports its build identity: bash bakes it in, the others have none" {
  run_lab "$LAB/probe.sh"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      [[ "${lines[0]}" == bash_version=?* ]]
      major=${lines[1]#version_major=}
      [ "$major" -ge 3 ]
      [[ "${lines[2]}" == release_status=?* ]]
      [ "${lines[3]}" = "machtype_consistent=yes" ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "${lines[0]}" = "bash_version=" ]
      [ "${lines[1]}" = "version_major=n/a" ]
      [ "${lines[3]}" = "machtype_consistent=n/a" ]
      [ "${lines[4]}" = "special_builtins=n/a" ]
      ;;
    *) false ;;
  esac
}

@test "bash marks exactly the Posix special built-ins plus source, as mkbuiltins lists them" {
  case $(lab_shell_family) in
    bash) ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) skip_reason=not-bash ;;
    *) false ;;
  esac
  run_lab "$LAB/probe.sh"
  [ "$status" -eq 0 ]
  if [ "${skip_reason-}" = not-bash ]; then
    [ "${lines[4]}" = "special_builtins=n/a" ]
  else
    # POSIX.1-2024 XCU 2.15 lists 15; bash adds source (builtins/mkbuiltins.c special_builtins[])
    [ "${lines[4]}" = "special_builtins=. : break continue eval exec exit export readonly return set shift source times trap unset " ]
  fi
}

@test "a prefix assignment before a special built-in persists in POSIX mode and in the strict shells" {
  run_lab "$LAB/probe.sh"
  [ "$status" -eq 0 ]
  last=${lines[${#lines[@]} - 1]}
  case $(lab_shell_family) in
    bash)
      # bash persists it only in POSIX mode (for example when started as sh)
      run_lab_c '[ -o posix ] && echo posix || echo default'
      case $output in
        posix) [ "$last" = "special_prefix_assignment=1" ] ;;
        default) [ "$last" = "special_prefix_assignment=unset" ] ;;
        *) false ;;
      esac
      ;;
    zsh) [ "$last" = "special_prefix_assignment=unset" ] ;;
    zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$last" = "special_prefix_assignment=1" ] ;;
    *) false ;;
  esac
}
