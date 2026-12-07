#!/usr/bin/env bats
# Tests for the sanitizing prologue and the portable idioms in probe.sh and reexec.sh.
# shellcheck disable=SC2016 # expansions inside single quotes belong to the shell under test

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/probe.sh"
  REEXEC="$BATS_TEST_DIRNAME/reexec.sh"
  lab_shell_words
}

# is_bash_posix_mode: succeed when the shell under test is bash running in POSIX mode.
is_bash_posix_mode() {
  local family
  family=$(lab_shell_family)
  [ "$family" = bash ] || return 1
  run_lab_c '[ -o posix ]'
  [ "$status" -eq 0 ]
}

@test "only posh keeps an IFS inherited from the environment, and the prologue resets it anyway" {
  run env IFS=x "${LAB_SHELL_WORDS[@]}" -c 'case $IFS in x) echo inherited ;; *) echo reset ;; esac'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh) [ "$output" = inherited ] ;;
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93 | dash) [ "$output" = reset ] ;;
    *) false ;;
  esac
  run env IFS=x "${LAB_SHELL_WORDS[@]}" "$PROBE" state
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'ifs=default' ]
}

@test "the prologue neutralizes variables that change shell and tool behavior" {
  polluted=(CDPATH=/tmp MAIL=/m MAILPATH=/mp GREP_OPTIONS=--color=always CLICOLOR_FORCE=1 LC_ALL=C.UTF-8 LANGUAGE=de)
  # Control: without the prologue every one of them reaches the script.
  run env "${polluted[@]}" "${LAB_SHELL_WORDS[@]}" -c \
    'echo "${CDPATH-unset} ${MAIL-unset} ${MAILPATH-unset} ${GREP_OPTIONS-unset} ${CLICOLOR_FORCE-unset} $LC_ALL $LANGUAGE"'
  [ "$status" -eq 0 ]
  [ "$output" = '/tmp /m /mp --color=always 1 C.UTF-8 de' ]
  run env "${polluted[@]}" "${LAB_SHELL_WORDS[@]}" "$PROBE" state
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = 'lc_all=C language=C dualcase=1' ]
  [ "${lines[2]}" = 'cdpath=unset mail=unset mailpath=unset grep_options=unset clicolor_force=unset' ]
}

@test "zsh gets emulate sh and NULLCMD, bash gets POSIX mode, the others are left alone" {
  run "${LAB_SHELL_WORDS[@]}" "$PROBE" state
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | zsh-sh) [ "${lines[3]}" = 'nullcmd=: posix=n/a' ] ;;
    bash) [ "${lines[3]}" = 'nullcmd=unset posix=on' ] ;;
    yash | busybox | posh | mksh | ksh93 | dash) [ "${lines[3]}" = 'nullcmd=unset posix=n/a' ] ;;
    *) false ;;
  esac
  # Control: a plain bash is not in POSIX mode unless it was started as sh.
  family=$(lab_shell_family)
  if [ "$family" = bash ]; then
    run_lab_c '[ -o posix ]'
    case ${LAB_SHELL_WORDS[0]##*/} in
      sh) [ "$status" -eq 0 ] ;;
      *) [ "$status" -ne 0 ] ;;
    esac
  fi
}

@test "native zsh does not split unquoted expansions, and the prologue makes it split" {
  run_lab_c 'x="a  b"; set -- $x; echo $#'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = 1 ] ;;
    zsh-sh | bash | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = 2 ] ;;
    *) false ;;
  esac
  run_lab "$PROBE" split
  [ "$status" -eq 0 ]
  [ "$output" = 'fields=2' ]
}

@test "quoted \"\$@\" and the guarded form give the same fields with and without arguments" {
  run_lab "$PROBE" args
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'plain=0' ]
  [ "${lines[1]}" = 'guarded=0' ]
  run_lab "$PROBE" args a '' ''
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'plain=3' ]
  [ "${lines[1]}" = 'guarded=3' ]
}

@test "only posh aborts on an empty \"\$@\" under set -u, and the guarded form never aborts" {
  run_lab "$PROBE" args-nounset
  case $(lab_shell_family) in
    posh)
      # posh 0.14.1 reports the unset @ inside the command substitution, which dies with an empty
      # result; the script itself goes on (no set -e), and the guarded form still counts 0.
      [ "$status" -eq 0 ]
      [[ ${lines[0]} == *': @: parameter not set' ]]
      [ "${lines[1]}" = 'plain=' ]
      [ "${lines[2]}" = 'guarded=0' ]
      ;;
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93 | dash)
      [ "$status" -eq 0 ]
      [ "${lines[0]}" = 'plain=0' ]
      [ "${lines[1]}" = 'guarded=0' ]
      ;;
    *) false ;;
  esac
  run_lab "$PROBE" args-nounset a b
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'plain=2' ]
  [ "${lines[1]}" = 'guarded=2' ]
}

@test "a PATH walk drops the empty field after a trailing colon everywhere except zsh" {
  run_lab "$PROBE" path-walk 'a::b:'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | zsh-sh) [ "$output" = $'a/\n./\nb/\n./' ] ;;
    bash | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = $'a/\n./\nb/' ] ;;
    *) false ;;
  esac
  run_lab "$PROBE" path-walk ':a'
  [ "$output" = $'./\na/' ]
  run_lab "$PROBE" path-walk '/usr/bin:/bin/'
  [ "$output" = $'/usr/bin/\n/bin/' ]
}

@test "append never field-splits or globs its value, and += is used only where it exists" {
  cd "$BATS_TEST_TMPDIR"
  : >'file one'
  : >file2
  run_lab "$PROBE" append
  [ "$status" -eq 0 ]
  [ "$output" = 'value=<ab c*>' ]
  run_lab "$PROBE" append-mech
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh) [ "$output" = plus-equals ] ;;
    dash | yash | busybox | posh) [ "$output" = eval-assign ] ;;
    *) false ;;
  esac
}

@test "arithmetic gives the same answer through the dollar-paren-paren path and the expr path" {
  run_lab "$PROBE" arith 2 '*' 3
  [ "$status" -eq 0 ]
  [ "$output" = 'mech=dollar-paren-paren val=6' ]
  run_lab "$PROBE" arith 1 - 1
  [ "$status" -eq 0 ]
  [ "$output" = 'mech=dollar-paren-paren val=0' ]
  run env LAB_NO_ARITH=1 "${LAB_SHELL_WORDS[@]}" "$PROBE" arith 2 '*' 3
  [ "$status" -eq 0 ]
  [ "$output" = 'mech=expr-command val=6' ]
  # expr exits 1 for a zero result; the fallback must not turn that into a failure.
  run env LAB_NO_ARITH=1 "${LAB_SHELL_WORDS[@]}" "$PROBE" arith 1 - 1
  [ "$status" -eq 0 ]
  [ "$output" = 'mech=expr-command val=0' ]
  run env LAB_NO_ARITH=1 "${LAB_SHELL_WORDS[@]}" "$PROBE" arith 1 - 2
  [ "$output" = 'mech=expr-command val=-1' ]
}

@test "lab_fn_exit gives an EXIT trap and the caller the same status" {
  run_lab "$PROBE" exit-trap
  [ "$status" -eq 42 ]
  [ "$output" = 'trap-sees=42' ]
}

@test "the X prefix compares operator-looking strings correctly" {
  run_lab "$PROBE" test-idiom
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 's=<!> same=y differs-from-x=y empty=n' ]
  [ "${lines[1]}" = 's=<-n> same=y differs-from-x=y empty=n' ]
  [ "${lines[2]}" = 's=<-z> same=y differs-from-x=y empty=n' ]
  [ "${lines[3]}" = 's=<(> same=y differs-from-x=y empty=n' ]
  [ "${lines[4]}" = 's=<)> same=y differs-from-x=y empty=n' ]
  [ "${lines[5]}" = 's=<=> same=y differs-from-x=y empty=n' ]
  [ "${lines[6]}" = 's=<-a> same=y differs-from-x=y empty=n' ]
  [ "${lines[7]}" = 's=<-o> same=y differs-from-x=y empty=n' ]
  [ "${lines[8]}" = 's=<-e> same=y differs-from-x=y empty=n' ]
  [ "${lines[9]}" = 's=<x> same=y differs-from-x=n empty=n' ]
  [ "${lines[10]}" = 's=<> same=y differs-from-x=y empty=y' ]
  [ "${#lines[@]}" -eq 11 ]
}

@test "printf reproduces every tricky word exactly" {
  run_lab "$PROBE" printf-exact
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 9 ]
  for i in 0 1 2 3 4 5 6 7 8; do
    case ${lines[$i]} in
      *' exact=yes') true ;;
      *) false ;;
    esac
  done
}

@test "the shell's own echo is not portable, even after the prologue" {
  run_lab "$PROBE" echo-class
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.2.57*)
          # Apple's /bin/bash 3.2.57 makes echo interpret escapes and print -n in posix mode, which the
          # prologue turns on; upstream 3.2.57 (the Alpine image's bash-3.2) keeps the bash behavior.
          case $(uname -s) in
            Darwin) [ "$output" = 'echo-backslash-n=interpreted echo-n=printed' ] ;;
            *) [ "$output" = 'echo-backslash-n=literal echo-n=honored' ] ;;
          esac
          ;;
        3.*)
          # Other 3.x builds were not measured; either known class is accepted.
          case $output in
            'echo-backslash-n=literal echo-n=honored' | 'echo-backslash-n=interpreted echo-n=printed') true ;;
            *) false ;;
          esac
          ;;
        *) [ "$output" = 'echo-backslash-n=literal echo-n=honored' ] ;;
      esac
      ;;
    zsh | zsh-sh) [ "$output" = 'echo-backslash-n=literal echo-n=honored' ] ;;
    dash) [ "$output" = 'echo-backslash-n=interpreted echo-n=honored' ] ;;
    ksh93) [ "$output" = 'echo-backslash-n=literal echo-n=honored' ] ;; # 93u+ on macOS, 93u+m 1.0.10 on Debian
    yash) [ "$output" = 'echo-backslash-n=interpreted echo-n=printed' ] ;;
    posh) [ "$output" = 'echo-backslash-n=interpreted echo-n=honored' ] ;;
    busybox | mksh) [ "$output" = 'echo-backslash-n=literal echo-n=honored' ] ;;
    *) false ;;
  esac
}

@test "a bare file name for dot is searched in PATH only, except in bash 3.2 and Alpine's BusyBox ash" {
  dir=$(mktemp -d "$BATS_TEST_TMPDIR/dot.XXXXXX")
  run_lab "$PROBE" dot-path "$dir"
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.*)
          [ "$status" -eq 0 ]
          [ "$output" = 'sourced=yes' ]
          ;;
        *)
          [ "$status" -ne 0 ]
          case $output in
            *sourced=*) false ;;
            *) true ;;
          esac
          ;;
      esac
      ;;
    zsh | zsh-sh | ksh93 | dash | yash | posh | mksh)
      [ "$status" -ne 0 ]
      case $output in
        *sourced=*) false ;;
        *) true ;;
      esac
      ;;
    busybox)
      # The same BusyBox 1.37.0 differs by build: Alpine's falls back to the current directory after
      # PATH, as bash 3.2 does, and Debian's fails like POSIX asks (measured in both matrix images).
      if [ -e /etc/alpine-release ]; then
        [ "$status" -eq 0 ]
        [ "$output" = 'sourced=yes' ]
      else
        [ "$status" -ne 0 ]
        case $output in
          *sourced=*) false ;;
          *) true ;;
        esac
      fi
      ;;
    *) false ;;
  esac
  # Control: a name with a slash is read from where it is, in every shell.
  run_lab "$PROBE" dot-anchored "$dir"
  [ "$status" -eq 0 ]
  [ "$output" = 'sourced=yes' ]
}

@test "cd searches CDPATH and prints the directory it found there, except in native zsh" {
  base=$(mktemp -d "$BATS_TEST_TMPDIR/base.XXXXXX")
  here=$(mktemp -d "$BATS_TEST_TMPDIR/here.XXXXXX")
  mkdir "$base/sub" "$here/sub"
  run_lab_c 'cd "$1" || exit 1; CDPATH=$2; export CDPATH; a=$(cd sub && pwd); b=$(cd ./sub && pwd); printf "[%s]\n" "$a"; printf "[%s]\n" "$b"' sh "$here" "$base"
  [ "$status" -eq 0 ]
  # Where CDPATH wins, cd prints the new directory and pwd prints it again.
  via_cdpath="[$base/sub"$'\n'"$base/sub]"
  direct="[$here/sub]"
  case $(lab_shell_family) in
    bash | yash | busybox | posh | mksh | dash)
      [ "$output" = "$via_cdpath"$'\n'"$direct" ]
      ;;
    zsh)
      # Native zsh tries the current directory before CDPATH, so cd stays silent.
      [ "$output" = "$direct"$'\n'"$direct" ]
      ;;
    zsh-sh)
      # zsh prints a directory under HOME in the ~ form.
      case $base in
        "$HOME"/*) via_cdpath="[~${base#"$HOME"}/sub"$'\n'"$base/sub]" ;;
        *) true ;;
      esac
      [ "$output" = "$via_cdpath"$'\n'"$direct" ]
      ;;
    ksh93)
      case $(lab_shell_version) in
        *93u+m*) [ "$output" = "$via_cdpath"$'\n'"$direct" ] ;;
        # ksh93u+ 2012 searches CDPATH even for a name that starts with ./
        *) [ "$output" = "$via_cdpath"$'\n'"$via_cdpath" ] ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "the re-exec keeps the pid, changes the shell, and the guard stops the loop" {
  expected_first=$("${LAB_SHELL_WORDS[@]}" "$REEXEC" --ident)
  expected_second=$(/bin/sh "$REEXEC" --ident)
  run env CONFIG_SHELL=/bin/sh "${LAB_SHELL_WORDS[@]}" "$REEXEC"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  pid1=${lines[0]#stage=1 pid=}
  pid1=${pid1%% *}
  pid2=${lines[1]#stage=2 pid=}
  pid2=${pid2%% *}
  [ -n "$pid1" ]
  [ "$pid1" = "$pid2" ]
  [ "${lines[0]}" = "stage=1 pid=$pid1 ident=$expected_first guard=unset" ]
  [ "${lines[1]}" = "stage=2 pid=$pid2 ident=$expected_second guard=no" ]
}

@test "CONFIG_SHELL is split into a command and arguments, and BASH_ENV runs once, not twice" {
  hook="$BATS_TEST_TMPDIR/bash-env.sh"
  printf 'echo bash_env_ran\n' >"$hook"
  run env BASH_ENV="$hook" CONFIG_SHELL="${LAB_SHELL_WORDS[*]}" "${LAB_SHELL_WORDS[@]}" "$REEXEC"
  [ "$status" -eq 0 ]
  ran=0
  for line in "${lines[@]}"; do
    [ "$line" = bash_env_ran ] && ran=$((ran + 1))
  done
  stages=0
  for line in "${lines[@]}"; do
    case $line in
      stage=*) stages=$((stages + 1)) ;;
      *) ;;
    esac
  done
  [ "$stages" -eq 2 ]
  if is_bash_posix_mode; then
    [ "$ran" -eq 0 ]
  else
    case $(lab_shell_family) in
      bash) [ "$ran" -eq 1 ] ;;
      zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$ran" -eq 0 ] ;;
      *) false ;;
    esac
  fi
}

@test "the tenth positional parameter needs braces, and only zsh reads dollar-10 as the tenth" {
  run_lab_c 'set a b c d e f g h i j; echo "$10 ${1}0 ${10}"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = 'j a0 j' ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = 'a0 a0 j' ] ;;
    *) false ;;
  esac
}

@test "brace expansion is a bash, zsh, and ksh feature that dash and sh-mode zsh leave literal" {
  run_lab_c 'echo a{b,c}d'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | ksh93 | mksh) [ "$output" = 'abd acd' ] ;;
    zsh-sh | dash | yash | busybox | posh) [ "$output" = 'a{b,c}d' ] ;;
    *) false ;;
  esac
}

@test "a redirection to a two-digit descriptor works in bash, and the others run a command named 10" {
  run_lab_c '( exec 10>&- ) 2>/dev/null; echo "status=$?"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash) [ "$output" = 'status=0' ] ;;
    dash | zsh | zsh-sh | ksh93 | mksh | posh) [ "$output" = 'status=127' ] ;;
    yash | busybox) [ "$output" = 'status=0' ] ;;
    *) false ;;
  esac
}

@test "double equals in a test command and the source builtin are bash spellings" {
  run_lab_c '( [ a == a ] ) 2>/dev/null; echo "dbleq=$?"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh-sh | ksh93 | yash | busybox | mksh) [ "$output" = 'dbleq=0' ] ;;
    dash | posh) [ "$output" = 'dbleq=2' ] ;;
    zsh) [ "$output" = 'dbleq=1' ] ;;
    *) false ;;
  esac
  run_lab_c '( source /dev/null ) 2>/dev/null; echo "source=$?"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh) [ "$output" = 'source=0' ] ;;
    dash | yash | posh) [ "$output" = 'source=127' ] ;;
    busybox | mksh | ksh93) [ "$output" = 'source=0' ] ;; # ksh93: 93u+ on macOS, 93u+m 1.0.10 on Debian
    *) false ;;
  esac
}

# sed_flavor: print gnu, busybox, or bsd (the macOS and FreeBSD family) for the sed on PATH.
sed_flavor() {
  local out
  out=$(sed --version 2>&1 </dev/null) || true
  case $out in
    *'GNU sed'*) echo gnu ;;
    *BusyBox*) echo busybox ;;
    *) echo bsd ;;
  esac
}

@test "a newline in a sed replacement is portable only as backslash-newline" {
  # The shell under test never changes which sed runs, so branch on the sed implementation.
  flavor=$(sed_flavor)
  # Portable form: the replacement is a backslash followed by a real newline.
  # The trailing x keeps the output from being trimmed to nothing.
  run_lab_c 'printf "AB\n" | sed "s/AB/\\
/"; printf x'
  [ "$status" -eq 0 ]
  [ "$output" = $'\n\nx' ]
  # Convenient form: the Autoconf manual says OpenBSD and Solaris sed read backslash-n as the letter n.
  run_lab_c 'printf "AB\n" | sed "s/AB/\\n/"; printf x'
  [ "$status" -eq 0 ]
  case $flavor in
    gnu | bsd) [ "$output" = $'\n\nx' ] ;;
    busybox)
      case $output in
        $'n\nx' | $'\n\nx') true ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "an unknown probe mode is rejected with status 2" {
  run_lab "$PROBE" no-such-mode
  [ "$status" -eq 2 ]
  case $output in
    *'unknown mode: no-such-mode'*) true ;;
    *) false ;;
  esac
}
