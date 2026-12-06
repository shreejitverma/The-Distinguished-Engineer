#!/usr/bin/env bats
# shellcheck disable=SC2016 # code strings are evaluated by the shell under test, so they are single-quoted on purpose
# Tests for "Choosing a Shell": capability probing, selection by capability, and the kernel and
# libc paths that decide which shell runs a script or a command string.

setup_file() {
  mkdir -p "$BATS_FILE_TMPDIR/bin"
  "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$BATS_FILE_TMPDIR/bin/shellprobe" "$BATS_TEST_DIRNAME/shellprobe.c"
  "${CC:-cc}" -O1 -Wall -Wextra -Werror -DSHOWARGV -o "$BATS_FILE_TMPDIR/bin/showargv" "$BATS_TEST_DIRNAME/shellprobe.c"
}

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  PROBE=$BATS_FILE_TMPDIR/bin/shellprobe
  SHOWARGV=$BATS_FILE_TMPDIR/bin/showargv
}

# --- capabilities.sh ---

@test "capabilities.sh prints a meta line and nine feature lines" {
  run_lab "$LAB/capabilities.sh"
  [ "$status" -eq 0 ]
  names=$(awk -F= '!/^meta / { printf "%s ", $1 }' <<<"$output")
  [ "$names" = "posix_core local pipefail dbl_bracket indexed_array assoc_array pattern_subst dollar_squote process_subst " ]
  nmeta=$(awk '/^meta / { n++ } END { print n + 0 }' <<<"$output")
  [ "$nmeta" -eq 1 ]
  # every value is yes or no, nothing else
  nbad=$(awk -F= '!/^meta / && $2 != "yes" && $2 != "no" { n++ } END { print n + 0 }' <<<"$output")
  [ "$nbad" -eq 0 ]
}

@test "capabilities.sh reports the documented feature table for each shell family" {
  run_lab "$LAB/capabilities.sh"
  [ "$status" -eq 0 ]
  meta=$(grep '^meta ' <<<"$output")
  got=$(awk -F= '!/^meta / { printf "%s ", $2 }' <<<"$output")
  got=${got% }
  # column order: posix_core local pipefail dbl_bracket indexed_array assoc_array pattern_subst dollar_squote process_subst
  case $(lab_shell_family) in
    bash)
      major=${meta#*bash_major=}
      major=${major%% *}
      posix=${meta#*posix=}
      if [ "$major" -ge 4 ]; then
        want='yes yes yes yes yes yes yes yes yes'
      elif [ "$posix" = yes ]; then
        # bash 3.2 as /bin/sh: no associative arrays, and POSIX mode turns process substitution off
        want='yes yes yes yes yes no yes yes no'
      else
        want='yes yes yes yes yes no yes yes yes'
      fi
      ;;
    zsh | zsh-sh) want='yes yes yes yes yes yes yes yes yes' ;;
    dash)
      # upstream dash 0.5.13 added both pipefail and $'...' and 0.5.12 has neither (Alpine 3.22),
      # but Debian 13's dash 0.5.12-12 backports pipefail alone, so $'...' implies pipefail, not the reverse
      pf=$(sed -n 's/^pipefail=//p' <<<"$output")
      dsq=$(sed -n 's/^dollar_squote=//p' <<<"$output")
      case $pf/$dsq in yes/yes | yes/no | no/no) ;; *) false ;; esac
      want="yes yes $pf no no no no $dsq no"
      ;;
    ksh93) want='yes no yes yes yes yes yes yes yes' ;;
    mksh) want='yes yes yes yes yes no yes yes no' ;;
    yash) want='yes yes yes yes yes no yes yes no' ;;
    posh) want='yes yes no no no no no no no' ;;
    # BusyBox 1.37.0 test.c glob-matches when invoked as [[, and ash.c compiles in <(...) where /dev/fd exists
    busybox) want='yes yes yes yes no no yes yes yes' ;;
    *) false ;;
  esac
  [ "$got" = "$want" ]
  case $(lab_shell_family) in
    bash) ;;
    *) [ "$meta" = "meta bash_major=- posix=-" ] ;;
  esac
}

@test "the pipefail capability agrees with what set -o pipefail does to a real pipeline" {
  run_lab "$LAB/capabilities.sh"
  pf=$(sed -n 's/^pipefail=//p' <<<"$output")
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'set -o pipefail 2>/dev/null && { false | true; echo "pf=$?"; }'
  case $pf in
    yes) [ "$output" = "pf=1" ] ;;
    no) [ -z "$output" ] ;;
    *) false ;;
  esac
}

@test "the dollar_squote capability agrees with what a dollar-single-quoted word expands to" {
  run_lab "$LAB/capabilities.sh"
  dsq=$(sed -n 's/^dollar_squote=//p' <<<"$output")
  run_lab_c "printf '<%s>' \$'a\\tb'"
  case $dsq in
    yes) [ "$output" = $'<a\tb>' ] ;;
    no) [ "$output" = '<$a\tb>' ] ;;
    *) false ;;
  esac
}

@test "a syntax error in one probe cannot abort the others" {
  # dash and mksh parse a whole file first; capabilities.sh reaches its last line only because
  # every probe runs through eval in a subshell
  run_lab "$LAB/capabilities.sh"
  [ "$status" -eq 0 ]
  last=$(awk -F= 'END { print $1 }' <<<"$output")
  [ "$last" = process_subst ]
}

# --- choose-shell.sh ---

@test "choose-shell skips a shell that lacks the feature and picks the one that has it" {
  # dash has no [[ ]] in any release; bash has it in every release
  run_lab "$LAB/choose-shell.sh" need:dbl_bracket dash bash
  [ "$status" -eq 0 ]
  [ "${output##*/}" = bash ]
}

@test "choose-shell returns the first qualifying candidate in command-line order" {
  run_lab "$LAB/choose-shell.sh" need:posix_core dash bash
  [ "$status" -eq 0 ]
  [ "${output##*/}" = dash ]
  run_lab "$LAB/choose-shell.sh" need:posix_core bash dash
  [ "$status" -eq 0 ]
  [ "${output##*/}" = bash ]
}

@test "choose-shell prints none and exits 1 when no candidate qualifies" {
  # dash has no typeset, so no associative arrays
  run_lab "$LAB/choose-shell.sh" need:assoc_array dash
  [ "$status" -eq 1 ]
  [ "$output" = none ]
}

@test "choose-shell requires every needed feature, not just one" {
  # dash passes posix_core but has no [[ ]], so a second need it cannot meet must reject it
  run_lab "$LAB/choose-shell.sh" need:posix_core need:dbl_bracket dash
  [ "$status" -eq 1 ]
  [ "$output" = none ]
}

@test "choose-shell skips candidates that are not installed" {
  run_lab "$LAB/choose-shell.sh" need:posix_core /nonexistent/shell dash
  [ "$status" -eq 0 ]
  [ "${output##*/}" = dash ]
}

@test "choose-shell rejects an unknown feature and a missing argument with status 2" {
  run_lab "$LAB/choose-shell.sh" need:no_such_feature dash
  [ "$status" -eq 2 ]
  run_lab "$LAB/choose-shell.sh" need:posix_core
  [ "$status" -eq 2 ]
  run_lab "$LAB/choose-shell.sh" dash
  [ "$status" -eq 2 ]
}

# --- the kernel: #! lines ---

@test "the kernel hands the interpreter the #! arguments, split on Darwin and whole on Linux" {
  script=$BATS_TEST_TMPDIR/shebang-args
  printf '#!%s -x -y\necho unused\n' "$SHOWARGV" >"$script"
  chmod +x "$script"
  run_lab_c '"$1" a "b c"' sh "$script"
  [ "$status" -eq 0 ]
  case $(uname -s) in
    Darwin)
      want="argc=6
argv[1]=<-x>
argv[2]=<-y>
argv[3]=<$script>
argv[4]=<a>
argv[5]=<b c>"
      ;;
    Linux)
      want="argc=5
argv[1]=<-x -y>
argv[2]=<$script>
argv[3]=<a>
argv[4]=<b c>"
      ;;
    *) false ;;
  esac
  [ "$output" = "$want" ]
}

@test "a #! line is only a comment when the interpreter is named on the command line" {
  script=$BATS_TEST_TMPDIR/bad-interp
  printf '#!/nonexistent/interpreter\necho ran\n' >"$script"
  chmod +x "$script"
  run_lab "$script"
  [ "$status" -eq 0 ]
  [ "$output" = ran ]
  run_lab_c '"$1"' sh "$script"
  [ "$status" -ne 0 ]
  [ "$output" != ran ]
}

@test "env finds the interpreter on PATH, so the first PATH match wins" {
  mkdir "$BATS_TEST_TMPDIR/one" "$BATS_TEST_TMPDIR/two"
  printf '#!/bin/sh\necho one\n' >"$BATS_TEST_TMPDIR/one/myinterp"
  printf '#!/bin/sh\necho two\n' >"$BATS_TEST_TMPDIR/two/myinterp"
  chmod +x "$BATS_TEST_TMPDIR/one/myinterp" "$BATS_TEST_TMPDIR/two/myinterp"
  script=$BATS_TEST_TMPDIR/via-env
  printf '#!/usr/bin/env myinterp\n' >"$script"
  chmod +x "$script"
  run_lab_c 'PATH=$2:$3:$PATH "$1"' sh "$script" "$BATS_TEST_TMPDIR/one" "$BATS_TEST_TMPDIR/two"
  [ "$status" -eq 0 ]
  [ "$output" = one ]
  run_lab_c 'PATH=$2:$3:$PATH "$1"' sh "$script" "$BATS_TEST_TMPDIR/two" "$BATS_TEST_TMPDIR/one"
  [ "$status" -eq 0 ]
  [ "$output" = two ]
}

@test "execve rejects a file without #! with ENOEXEC; execvp falls back to sh in glibc and Apple libc, not musl" {
  script=$BATS_TEST_TMPDIR/no-shebang
  printf 'echo noshebang "$0"\n' >"$script"
  chmod +x "$script"
  run_lab_c '"$1" execve "$2"' sh "$PROBE" "$script"
  [ "$status" -eq 1 ]
  [ "$output" = "errno=ENOEXEC" ]
  run_lab_c '"$1" execvp "$2"' sh "$PROBE" "$script"
  case $("$PROBE" libc) in
    glibc | apple)
      [ "$status" -eq 0 ]
      [ "$output" = "noshebang $script" ]
      ;;
    musl)
      # musl's __execvpe returns execve's ENOEXEC unchanged: no sh fallback, unlike POSIX.1-2024
      [ "$status" -eq 1 ]
      [ "$output" = "errno=ENOEXEC" ]
      ;;
    *) false ;;
  esac
}

# --- libc: system() and popen() ---

@test "system() runs sh -c and ignores the SHELL environment variable" {
  run_lab_c 'SHELL=/bin/zsh "$1" system "echo \"\$0 \${ZSH_VERSION-nozsh}\""' sh "$PROBE"
  [ "$status" -eq 0 ]
  [ "$output" = "sh nozsh
status=0" ]
}

@test "popen() runs sh -c and ignores the SHELL environment variable" {
  run_lab_c 'SHELL=/bin/zsh "$1" popen "echo \"\$0 \${ZSH_VERSION-nozsh}\""' sh "$PROBE"
  [ "$status" -eq 0 ]
  [ "$output" = "sh nozsh
status=0" ]
}

# --- startup cost ---

@test "spawn mode really spawns N children and reports a mean in microseconds" {
  count=$BATS_TEST_TMPDIR/count
  : >"$count"
  run_lab_c '"$1" spawn 5 /bin/sh -c "echo x >>\"\$1\"" sh "$2"' sh "$PROBE" "$count"
  [ "$status" -eq 0 ]
  case $output in
    "spawns=5 per_spawn_us="*) ;;
    *) false ;;
  esac
  us=${output#*per_spawn_us=}
  case $us in
    '' | *[!0-9]*) false ;;
    *) ;;
  esac
  nlines=$(awk 'END { print NR }' "$count")
  [ "$nlines" -eq 5 ]
}

@test "spawn mode fails for a program that does not exist and for a bad count" {
  run_lab_c '"$1" spawn 3 /nonexistent/program' sh "$PROBE"
  [ "$status" -eq 1 ]
  run_lab_c '"$1" spawn 0 /bin/sh' sh "$PROBE"
  [ "$status" -eq 2 ]
}
