#!/usr/bin/env bats
# Tests for mini-configure, a miniature of the shell structure GNU Autoconf generates.

setup() {
  load ../lib/lab
  LABDIR=$BATS_TEST_DIRNAME
  DIST=$BATS_TEST_TMPDIR/dist
  BUILD=$BATS_TEST_TMPDIR/build
  mkdir -p "$DIST" "$BUILD"
  cp "$LABDIR/mini-configure" "$LABDIR/src/Makefile.in" "$LABDIR/src/config.h.in" "$DIST/"
  cd "$BUILD" || return 1
}

# run_lab_env NAME=VALUE... -- SCRIPT [ARG...]: like run_lab, but with the variables in the
# environment of the shell under test only (an assignment such as IFS=: must not reach bats).
run_lab_env() {
  local envs=()
  while [ "$1" != -- ]; do
    envs+=("$1")
    shift
  done
  shift
  lab_shell_words
  run env "${envs[@]}" "${LAB_SHELL_WORDS[@]}" "$@"
}

configure() { run_lab "$DIST/mini-configure" "$@"; }

# inode FILE: print the inode number of FILE.
# shellcheck disable=SC2012,SC2312 # ls -i is the portable inode printer; a failing ls fails the comparison
inode() { ls -i "$1" | awk '{ print $1 }'; }

@test "--help exits 0, documents the options, and creates no files" {
  configure --help
  [ "$status" -eq 0 ]
  case $output in
    *"--cache-file=FILE"*"--prefix=PREFIX"*) ;;
    *) false ;;
  esac
  files=$(ls -A "$BUILD")
  [ -z "$files" ]
}

@test "a plain run creates exactly the documented files and leaves no conftest files" {
  configure
  [ "$status" -eq 0 ]
  files=$(LC_ALL=C ls "$BUILD")
  [ "$files" = "$(printf 'Makefile\nconfig.h\nconfig.log\nconfig.status\nran.marker')" ]
}

@test "defaults: prefix is /usr/local and the other directories stay unexpanded make references" {
  configure
  [ "$status" -eq 0 ]
  grep -Fx -- 'prefix = /usr/local' Makefile
  # shellcheck disable=SC2016 # the dollar signs are literal Makefile text
  grep -Fx -- 'exec_prefix = ${prefix}' Makefile
  # shellcheck disable=SC2016 # the dollar signs are literal Makefile text
  grep -Fx -- 'bindir = ${exec_prefix}/bin' Makefile
  grep -Fx -- 'DEFS = -DHAVE_CONFIG_H' Makefile
}

@test "--prefix replaces the default and bindir is still left to make" {
  configure --prefix=/opt/lab
  [ "$status" -eq 0 ]
  grep -Fx -- 'prefix = /opt/lab' Makefile
  # shellcheck disable=SC2016 # the dollar signs are literal Makefile text
  grep -Fx -- 'bindir = ${exec_prefix}/bin' Makefile
}

@test "config.status substitutes values holding & | backslash quotes and @ verbatim" {
  configure 'EXTRA=x&y|z\w "q" a@b'
  [ "$status" -eq 0 ]
  grep -Fx -- 'EXTRA = x&y|z\w "q" a@b' Makefile
}

@test "config.status leaves a token that is not a substituted variable alone" {
  configure
  [ "$status" -eq 0 ]
  grep -Fx -- 'UNKNOWN = @NOT_A_SUBST@' Makefile
}

@test "control: a naive sed substitution mangles an ampersand in the value" {
  # shellcheck disable=SC2016 # the sed program belongs to the shell under test
  run_lab_c 'printf "%s\n" "EXTRA = @EXTRA@" | sed "s|@EXTRA@|x&y|"'
  [ "$status" -eq 0 ]
  [ "$output" = 'EXTRA = x@EXTRA@y' ]
}

@test "a VAR=VALUE argument is exported and reaches the Makefile" {
  configure CFLAGS=-DLAB_FLAG=1
  [ "$status" -eq 0 ]
  grep -Fx -- 'CFLAGS = -DLAB_FLAG=1' Makefile
}

@test "an invalid variable name in VAR=VALUE is rejected" {
  configure '1X=y'
  [ "$status" -eq 1 ]
  case $output in
    *"invalid variable name: '1X'"*) ;;
    *) false ;;
  esac
  [ ! -e config.status ]
}

@test "a feature name with a shell metacharacter is rejected before it reaches eval" {
  configure '--enable-x;touch injected'
  [ "$status" -eq 1 ]
  case $output in
    *"invalid feature name"*) ;;
    *) false ;;
  esac
  set -- injected*
  [ "$1" = 'injected*' ]
}

@test "an unknown option is an error" {
  configure --bogus
  [ "$status" -eq 1 ]
  case $output in
    *"unrecognized option: '--bogus'"*) ;;
    *) false ;;
  esac
}

@test "a known feature is silent and an unknown one only warns unless checking is fatal" {
  configure --enable-feature-x --with-pkg=foo --disable-feature-x
  [ "$status" -eq 0 ]
  case $output in
    *unrecognized*) false ;;
    *) ;;
  esac
  rm -f Makefile config.h config.log config.status
  configure --enable-bogus-thing
  [ "$status" -eq 0 ]
  case $output in
    *"WARNING: unrecognized options: --enable-bogus-thing"*) ;;
    *) false ;;
  esac
  [ -f Makefile ]
  rm -f Makefile config.h config.log config.status
  configure --enable-bogus-thing --enable-option-checking=fatal
  [ "$status" -eq 1 ]
  case $output in
    *"error: unrecognized options: --enable-bogus-thing"*) ;;
    *) false ;;
  esac
  [ ! -e config.status ]
  configure --enable-bogus-thing --enable-option-checking=no
  [ "$status" -eq 0 ]
  case $output in
    *unrecognized*) false ;;
    *) ;;
  esac
}

@test "header and function checks compile and link real programs and say no when they fail" {
  configure
  [ "$status" -eq 0 ]
  case $output in
    *"checking for stdio.h... yes"*"checking for mini_no_such_header.h... no"*) ;;
    *) false ;;
  esac
  case $output in
    *"checking for printf... yes"*"checking for mini_no_such_func... no"*) ;;
    *) false ;;
  esac
  grep -Fx -- '#define HAVE_STDIO_H 1' config.h
  grep -Fx -- '/* #undef HAVE_MINI_NO_SUCH_HEADER_H */' config.h
  grep -Fx -- '#define HAVE_PRINTF 1' config.h
  grep -Fx -- '/* #undef HAVE_MINI_NO_SUCH_FUNC */' config.h
  grep -Fx -- '#define SIZEOF_INT 4' config.h
}

@test "config.log records each command and the failing program with a bar prefix" {
  configure
  [ "$status" -eq 0 ]
  grep -F -- '-c conftest.c' config.log
  grep -Fx -- 'mini-configure: result: yes' config.log
  grep -Fx -- '| #include <mini_no_such_header.h>' config.log
  grep -Fx -- 'mini-configure: failed program was:' config.log
  grep -Fx -- '#define HAVE_STDIO_H 1' config.log
}

@test "-C writes config.cache and a second run reuses it without recompiling the header test" {
  configure -C
  [ "$status" -eq 0 ]
  grep -Fx -- "ac_cv_header_stdio_h='yes'" config.cache
  grep -F -- '-c conftest.c' config.log
  configure -C
  [ "$status" -eq 0 ]
  case $output in
    *"checking for stdio.h... (cached) yes"*) ;;
    *) false ;;
  esac
  if grep -F -- '-c conftest.c' config.log; then
    false
  fi
}

@test "a stale cache entry is trusted over the real system" {
  printf "ac_cv_header_stdio_h='no'\n" >config.cache
  configure -C
  [ "$status" -eq 0 ]
  case $output in
    *"checking for stdio.h... (cached) no"*) ;;
    *) false ;;
  esac
  grep -Fx -- '/* #undef HAVE_STDIO_H */' config.h
}

@test "changing a precious variable under -C is an error, and without -C it is not" {
  configure -C
  [ "$status" -eq 0 ]
  configure -C CFLAGS=-O0
  [ "$status" -eq 1 ]
  case $output in
    *"'CFLAGS' was not set in the previous run"*"changes in the environment can compromise the build"*) ;;
    *) false ;;
  esac
  rm -f config.cache
  configure CFLAGS=-O0
  [ "$status" -eq 0 ]
}

@test "the cache file is read from the current directory, never searched for in PATH" {
  mkdir "$BATS_TEST_TMPDIR/decoy"
  printf 'ac_cv_header_stdio_h=decoy\n' >"$BATS_TEST_TMPDIR/decoy/cache.sh"
  printf 'ac_cv_header_stdio_h=real\n' >cache.sh
  run_lab_env "PATH=$BATS_TEST_TMPDIR/decoy:$PATH" -- "$DIST/mini-configure" --cache-file=cache.sh
  [ "$status" -eq 0 ]
  case $output in
    *"checking for stdio.h... (cached) real"*) ;;
    *) false ;;
  esac
}

@test "control: POSIX dot searches PATH for a bare name, so the decoy wins without ./" {
  mkdir "$BATS_TEST_TMPDIR/decoy"
  printf 'ac_cv_header_stdio_h=decoy\n' >"$BATS_TEST_TMPDIR/decoy/cache.sh"
  printf 'ac_cv_header_stdio_h=real\n' >cache.sh
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_env "PATH=$BATS_TEST_TMPDIR/decoy:$PATH" -- -c '. cache.sh; echo "$ac_cv_header_stdio_h"'
  [ "$status" -eq 0 ]
  [ "$output" = decoy ]
}

@test "a native run executes the sizeof test program" {
  configure
  [ "$status" -eq 0 ]
  case $output in
    *"checking whether we are cross compiling... no"*) ;;
    *) false ;;
  esac
  [ -f ran.marker ]
}

@test "--host and --build that differ select cross mode, which refuses to run a test program" {
  configure --host=aaa-bbb-ccc --build=ddd-eee-fff
  [ "$status" -eq 1 ]
  case $output in
    *"checking whether we are cross compiling... yes"*"cannot run test program while cross compiling"*) ;;
    *) false ;;
  esac
  [ ! -e ran.marker ]
  [ ! -e config.status ]
}

@test "in cross mode a preset cache variable supplies the answer and no program runs" {
  configure --host=aaa-bbb-ccc --build=ddd-eee-fff ac_cv_sizeof_int=4
  [ "$status" -eq 0 ]
  case $output in
    *"checking for size of int... (cached) 4"*) ;;
    *) false ;;
  esac
  [ ! -e ran.marker ]
  grep -Fx -- '#define SIZEOF_INT 4' config.h
}

@test "--host alone leaves the answer to a run test, which succeeds natively" {
  configure --host=aaa-bbb-ccc
  [ "$status" -eq 0 ]
  case $output in
    *"checking whether we are cross compiling... no"*) ;;
    *) false ;;
  esac
}

@test "--host alone with a compiler whose output cannot run exits 77" {
  configure --host=aaa-bbb-ccc "CC=$LABDIR/fake-cc"
  [ "$status" -eq 77 ]
  case $output in
    *"cannot run C compiled programs."*"use '--host'"*) ;;
    *) false ;;
  esac
}

@test "a compiler that cannot create executables exits 77 and a missing compiler exits 1" {
  configure CC=false
  [ "$status" -eq 77 ]
  case $output in
    *"C compiler cannot create executables"*) ;;
    *) false ;;
  esac
  [ ! -e config.status ]
  configure CC=/nonexistent/cc
  [ "$status" -eq 1 ]
  case $output in
    *"no acceptable C compiler found in \$PATH"*) ;;
    *) false ;;
  esac
}

@test "the preamble resets IFS, LC_ALL, and CDPATH and restores word splitting" {
  run_lab_env IFS=: LC_ALL=de_DE.UTF-8 CDPATH=/nonexistent -- "$DIST/mini-configure"
  [ "$status" -eq 0 ]
  grep -Fx -- 'preamble: ifs_ok=yes lc_all=C reexeced=no cdpath=unset split=2' config.log
}

@test "control: only posh keeps an IFS inherited from the environment" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_env IFS=: -- -c 'case $IFS in :) echo inherited ;; *) echo reset ;; esac'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh) [ "$output" = inherited ] ;;
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93 | dash) [ "$output" = reset ] ;;
    *) false ;;
  esac
}

@test "control: native zsh does not split an unquoted expansion without the preamble" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'x="a  b"; set -- $x; echo "$#"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = 1 ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = 2 ] ;;
    *) false ;;
  esac
}

@test "CONFIG_SHELL re-executes the script once, keeps -x, and marks the second pass" {
  # shellcheck disable=SC2016 # the wrapper script must contain the literal $* and $@
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/reexec.log"\nexec /bin/sh "$@"\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/shwrap"
  chmod +x "$BATS_TEST_TMPDIR/shwrap"
  run_lab_env "CONFIG_SHELL=$BATS_TEST_TMPDIR/shwrap" -- -x "$DIST/mini-configure" --prefix=/opt/lab
  [ "$status" -eq 0 ]
  nlines=$(grep -c '' "$BATS_TEST_TMPDIR/reexec.log")
  [ "$nlines" -eq 1 ]
  first=$(head -n 1 "$BATS_TEST_TMPDIR/reexec.log")
  [ "$first" = "-x $DIST/mini-configure --prefix=/opt/lab" ]
  grep -F -- 'reexeced=yes' config.log
  grep -Fx -- 'prefix = /opt/lab' Makefile
}

@test "without CONFIG_SHELL the script does not re-execute" {
  configure
  [ "$status" -eq 0 ]
  grep -F -- 'reexeced=no' config.log
}

@test "a CONFIG_SHELL that cannot be executed fails the run" {
  lab_shell_words
  if env CONFIG_SHELL=/nonexistent/sh "${LAB_SHELL_WORDS[@]}" "$DIST/mini-configure" >"$BATS_TEST_TMPDIR/out" 2>&1; then
    false
  fi
  [ ! -e config.status ]
}

@test "a build directory separate from the source directory leaves the source directory alone" {
  before=$(LC_ALL=C ls -A "$DIST")
  configure
  [ "$status" -eq 0 ]
  after=$(LC_ALL=C ls -A "$DIST")
  [ "$before" = "$after" ]
  grep -Fx -- "srcdir = $DIST" Makefile
}

@test "configuring in the source directory records srcdir as a dot" {
  cd "$DIST" || return 1
  run_lab ./mini-configure
  [ "$status" -eq 0 ]
  grep -Fx -- 'srcdir = .' Makefile
  [ -f "$DIST/config.status" ]
}

@test "a srcdir without the sources is an error" {
  mkdir "$BATS_TEST_TMPDIR/empty"
  configure "--srcdir=$BATS_TEST_TMPDIR/empty"
  [ "$status" -eq 1 ]
  case $output in
    *"cannot find sources (Makefile.in) in $BATS_TEST_TMPDIR/empty"*) ;;
    *) false ;;
  esac
}

@test "re-running config.status keeps an unchanged output file and replaces a changed one" {
  configure
  [ "$status" -eq 0 ]
  header=$(inode config.h)
  makefile=$(inode Makefile)
  run_lab ./config.status
  [ "$status" -eq 0 ]
  case $output in
    *"config.h is unchanged"*"Makefile is unchanged"* | *"Makefile is unchanged"*"config.h is unchanged"*) ;;
    *) false ;;
  esac
  header2=$(inode config.h)
  makefile2=$(inode Makefile)
  [ "$header2" = "$header" ]
  [ "$makefile2" = "$makefile" ]
  printf 'EXTRA2 = more\n' >>"$DIST/Makefile.in"
  run_lab ./config.status
  [ "$status" -eq 0 ]
  case $output in
    *"creating Makefile"*) ;;
    *) false ;;
  esac
  header2=$(inode config.h)
  makefile2=$(inode Makefile)
  [ "$header2" = "$header" ]
  [ "$makefile2" != "$makefile" ]
  grep -Fx -- 'EXTRA2 = more' Makefile
}

@test "config.status --recheck re-runs configure with the original arguments and --no-create" {
  configure --prefix=/opt/lab 'EXTRA=a b'
  [ "$status" -eq 0 ]
  makefile=$(inode Makefile)
  printf '# stale marker\n' >>config.status
  run_lab ./config.status --recheck
  [ "$status" -eq 0 ]
  case $output in
    *"running CONFIG_SHELL=/bin/sh $DIST/mini-configure --prefix=/opt/lab EXTRA=a b --no-create"*) ;;
    *) false ;;
  esac
  makefile2=$(inode Makefile)
  if grep -F -- 'stale marker' config.status; then
    false
  fi
  [ "$makefile2" = "$makefile" ]
  grep -F -- 'reexeced=yes' config.log
  grep -F -- "'--no-create'" config.log
  run_lab ./config.status
  [ "$status" -eq 0 ]
  grep -Fx -- 'prefix = /opt/lab' Makefile
  grep -Fx -- 'EXTRA = a b' Makefile
}

@test "a repeated option is accepted and the last --prefix wins" {
  configure --prefix=/first --prefix=/second
  [ "$status" -eq 0 ]
  grep -Fx -- 'prefix = /second' Makefile
}
