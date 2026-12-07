#!/usr/bin/env bats

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/landscape-probe.sh"
}

@test "probe identify reports the detected shell family" {
  run_lab "$PROBE" identify
  [ "$status" -eq 0 ]
  expected=$(lab_shell_family)
  case "$expected" in
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$output" = "family: $expected" ]
      ;;
    *)
      false
      ;;
  esac
}

@test "indexed array assignment: support and index base conform to shell family" {
  run_lab "$PROBE" check-array
  case $(lab_shell_family) in
    bash | zsh-sh | ksh93 | mksh)
      # zsh --emulate sh sets KSH_ARRAYS, which numbers elements from zero.
      [ "$status" -eq 0 ]
      [ "$output" = "array: supported base=0" ]
      ;;
    zsh | yash)
      # Native zsh and yash number array elements from one, like positional parameters.
      [ "$status" -eq 0 ]
      [ "$output" = "array: supported base=1" ]
      ;;
    dash | posh | busybox)
      [ "$status" -eq 1 ]
      [ "$output" = "array: unsupported" ]
      ;;
    *)
      false
      ;;
  esac
}

@test "double bracket conditional keyword support" {
  run_lab "$PROBE" check-dbracket
  probe_status=$status
  probe_output=$output
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash)
      [ "$probe_status" -eq 0 ]
      [ "$probe_output" = "dbracket: supported" ]
      ;;
    dash | posh)
      [ "$probe_status" -eq 1 ]
      [ "$probe_output" = "dbracket: unsupported" ]
      ;;
    busybox)
      # BusyBox compiles "[[" and "set -o pipefail" in under the same option,
      # CONFIG_ASH_BASH_COMPAT, so the two must agree in any one build.
      run_lab_c '(set -o pipefail) 2>/dev/null'
      if [ "$status" -eq 0 ]; then
        [ "$probe_status" -eq 0 ]
        [ "$probe_output" = "dbracket: supported" ]
      else
        [ "$probe_status" -eq 1 ]
        [ "$probe_output" = "dbracket: unsupported" ]
      fi
      ;;
    *)
      false
      ;;
  esac
}

@test "unquoted expansion field splitting respects POSIX vs native zsh" {
  run_lab "$PROBE" check-wordsplit
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh)
      [ "$output" = "wordsplit: 1" ]
      ;;
    bash | zsh-sh | dash | posh | busybox | ksh93 | mksh | yash)
      [ "$output" = "wordsplit: 2" ]
      ;;
    *)
      false
      ;;
  esac
}

@test "pipefail option availability across shells" {
  run_lab "$PROBE" check-pipefail
  probe_status=$status
  probe_output=$output
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash)
      [ "$probe_status" -eq 0 ]
      [ "$probe_output" = "pipefail: supported" ]
      ;;
    posh)
      [ "$probe_status" -eq 1 ]
      [ "$probe_output" = "pipefail: unsupported" ]
      ;;
    dash | busybox)
      # Build dependent: dash gained pipefail upstream after 0.5.12 (Debian backports it),
      # and BusyBox ash has it only with CONFIG_ASH_BASH_COMPAT. So the probe must agree
      # with whether the shell accepts the option at all, and an accepted option must work.
      run_lab_c '(set -o pipefail) 2>/dev/null'
      if [ "$status" -eq 0 ]; then
        [ "$probe_status" -eq 0 ]
        [ "$probe_output" = "pipefail: supported" ]
      else
        [ "$probe_status" -eq 1 ]
        [ "$probe_output" = "pipefail: unsupported" ]
      fi
      ;;
    *)
      false
      ;;
  esac
}

@test "script without shebang: ENOEXEC fallback runs under the interpreter the family documents" {
  # mksh and posh honor EXECSHELL when it is set, so the test must not inherit one.
  unset EXECSHELL
  # shellcheck disable=SC2016 # the expansions belong to the generated script and to /bin/sh
  tag='${BASH_VERSION+bash}${ZSH_VERSION+zsh}${KSH_VERSION+ksh}${YASH_VERSION+yash}${BB_ASH_VERSION+busybox}${POSH_VERSION+posh}'
  # The identity of /bin/sh is the oracle for shells that re-exec it.
  sh_tag=$(/bin/sh -c "printf '%s' \"$tag\"")
  noshebang="$BATS_TEST_TMPDIR/noshebang.sh"
  # shellcheck disable=SC2016 # expressions inside single quotes belong to the generated script
  printf 'printf "enoexec_ran: %%s\\n" "$1"\nprintf "interp: %%s\\n" "%s"\nprintf "exe: %%s\\n" "$(readlink /proc/$$/exe 2>/dev/null)"\n' "$tag" >"$noshebang"
  chmod +x "$noshebang"
  lab_shell_words
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  bb_version=$("${LAB_SHELL_WORDS[@]}" -c 'printf "%s" "${BB_ASH_VERSION-}"' 2>/dev/null) || bb_version=
  run_lab "$PROBE" check-enoexec "$noshebang" "verified-payload"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "enoexec_ran: verified-payload" ]
  case $(lab_shell_family) in
    bash)
      # bash-5.3 execute_cmd.c shell_execve: the forked child interprets the file itself.
      expect=bash
      ;;
    busybox)
      # busybox-1.37.0 ash.c tryexec: re-executes itself, never /bin/sh.
      if [ -n "$bb_version" ]; then
        expect=busybox
      else
        # Debian's build sets no BB_ASH_VERSION, so the re-executed shell is identified by its executable.
        expect=
        [[ ${lines[2]} == "exe: "*/busybox ]]
      fi
      ;;
    ksh93)
      # ksh93 path.c: the forked child runs exscript in-process.
      expect=ksh
      ;;
    yash)
      # yash exec.c exec_fall_back_on_sh: itself through /proc/self/exe when the build chose that path,
      # else the system sh; Alpine's 2.58.1 binary does not contain the path and runs /bin/sh.
      yash_bin=$(command -v "${LAB_SHELL_WORDS[0]}")
      # shellcheck disable=SC2312 # the pipeline checks whether the binary embeds /proc/self/exe
      if [ -e /proc/self/exe ] && LC_ALL=C tr '\0' '\n' <"$yash_bin" | grep -Fq /proc/self/exe; then
        expect=yash
      else
        expect=$sh_tag
      fi
      ;;
    dash | zsh | zsh-sh | posh | mksh)
      # dash exec.c tryexec, zsh exec.c zexecve, posh and mksh scriptexec: the system shell.
      expect=$sh_tag
      ;;
    *)
      false
      ;;
  esac
  [ "${lines[1]}" = "interp: $expect" ]
}

@test "shebang line: Linux passes the rest of the line as one argument, Darwin splits it on blanks" {
  helper="$BATS_TEST_TMPDIR/argv-dump"
  "${CC:-cc}" -o "$helper" "$BATS_TEST_DIRNAME/argv-dump.c"
  script="$BATS_TEST_TMPDIR/shebang.sh"
  printf '#!%s -x  y   z\nexit 0\n' "$helper" >"$script"
  chmod +x "$script"
  # shellcheck disable=SC2016 # "$1" must expand in the shell under test, not here
  run_lab_c '"$1" extra' lab "$script"
  [ "$status" -eq 0 ]
  case $(uname -s) in
    Linux)
      # argv: interpreter, one string "-x  y   z" (inner blanks kept), script, extra.
      expected=$(printf 'argc=4\nargv[0]=%s\nargv[1]=-x  y   z\nargv[2]=%s\nargv[3]=extra' "$helper" "$script")
      ;;
    Darwin)
      # argv: interpreter, "-x", "y", "z", script, extra.
      expected=$(printf 'argc=6\nargv[0]=%s\nargv[1]=-x\nargv[2]=y\nargv[3]=z\nargv[4]=%s\nargv[5]=extra' "$helper" "$script")
      ;;
    *)
      false
      ;;
  esac
  [ "$output" = "$expected" ]
}

# make_chain COUNT: write COUNT scripts s1..sCOUNT in the test directory, where s1 names the
# compiled argv-dump as its interpreter and s(k) names s(k-1); prints the path of the last one.
make_chain() {
  local prev=$1 i=1 dir=$BATS_TEST_TMPDIR
  while [ "$i" -le "$2" ]; do
    printf '#!%s\n' "$prev" >"$dir/s$i"
    chmod +x "$dir/s$i"
    prev=$dir/s$i
    i=$((i + 1))
  done
  printf '%s' "$prev"
}

@test "execve reports ENOEXEC for a file without a shebang, and ENOENT for a missing interpreter" {
  tryexec="$BATS_TEST_TMPDIR/try-exec"
  "${CC:-cc}" -o "$tryexec" "$BATS_TEST_DIRNAME/try-exec.c"
  printf 'echo not-run\n' >"$BATS_TEST_TMPDIR/noshebang"
  chmod +x "$BATS_TEST_TMPDIR/noshebang"
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c '"$1" "$2"' lab "$tryexec" "$BATS_TEST_TMPDIR/noshebang"
  [ "$status" -eq 99 ]
  [ "$output" = "execv failed: ENOEXEC" ]
  printf '#!%s/no-such-interpreter\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/nointerp"
  chmod +x "$BATS_TEST_TMPDIR/nointerp"
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c '"$1" "$2"' lab "$tryexec" "$BATS_TEST_TMPDIR/nointerp"
  [ "$status" -eq 99 ]
  [ "$output" = "execv failed: ENOENT" ]
}

@test "interpreter chain: Linux allows five scripts then ELOOP, Darwin refuses a script as interpreter" {
  tryexec="$BATS_TEST_TMPDIR/try-exec"
  dump="$BATS_TEST_TMPDIR/argv-dump"
  "${CC:-cc}" -o "$tryexec" "$BATS_TEST_DIRNAME/try-exec.c"
  "${CC:-cc}" -o "$dump" "$BATS_TEST_DIRNAME/argv-dump.c"
  one=$(make_chain "$dump" 1)
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c '"$1" "$2"' lab "$tryexec" "$one"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "argv[0]=$dump" ]
  case $(uname -s) in
    Linux)
      # fs/exec.c exec_binprm allows depth 0..5, so the original script plus four script
      # interpreters (execve(2): "four recursions") run, and a sixth script fails with ELOOP.
      five=$(make_chain "$dump" 5)
      # shellcheck disable=SC2016 # expand the variables in the shell under test
      run_lab_c '"$1" "$2"' lab "$tryexec" "$five"
      [ "$status" -eq 0 ]
      [ "${lines[1]}" = "argv[0]=$dump" ]
      six=$(make_chain "$dump" 6)
      # shellcheck disable=SC2016 # expand the variables in the shell under test
      run_lab_c '"$1" "$2"' lab "$tryexec" "$six"
      [ "$status" -eq 99 ]
      [ "$output" = "execv failed: ELOOP" ]
      ;;
    Darwin)
      # Measured on macOS 27.3: a script whose interpreter is itself a script fails with ENOEXEC.
      two=$(make_chain "$dump" 2)
      # shellcheck disable=SC2016 # expand the variables in the shell under test
      run_lab_c '"$1" "$2"' lab "$tryexec" "$two"
      [ "$status" -eq 99 ]
      [ "$output" = "execv failed: ENOEXEC" ]
      ;;
    *)
      false
      ;;
  esac
}
