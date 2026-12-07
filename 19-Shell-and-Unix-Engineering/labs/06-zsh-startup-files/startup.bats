#!/usr/bin/env bats
# Which startup files the shell under test reads, for each way of starting it.
# A fixture home directory (fixture.sh) holds one marker file per startup file; every marker
# appends its own name to "$LOG", so the log is the ordered list of files the shell read.
# The shell under test is started with its own flags through run_lab, never through a fixed name.

setup() {
  load ../lib/lab
  family=$(lab_shell_family)
  HOME="$BATS_TEST_TMPDIR/home"
  LOG="$BATS_TEST_TMPDIR/log"
  ENV="$HOME/envfile"
  BASH_ENV="$HOME/bashenvfile"
  export HOME LOG ENV BASH_ENV
  unset ZDOTDIR
  run_lab "$BATS_TEST_DIRNAME/fixture.sh" "$HOME"
  [ "$status" -eq 0 ]
  # bash invoked as sh is a different shell for startup purposes; name it separately.
  if [ "$family" = bash ]; then
    run_lab_c '[ -o posix ]'
    if [ "$status" -eq 0 ]; then family=bash-posix; fi
  fi
  : >"$LOG"
}

# trace ARG...: truncate the log, run the shell under test with ARG..., set got to the names
# of the startup files it read, in order, separated by single spaces.
trace() {
  : >"$LOG"
  run_lab "$@"
  got=$(tr '\n' ' ' <"$LOG")
  got=${got% }
}

# no_zsh_files: succeed only if no zsh startup marker (every one starts with z) was read.
no_zsh_files() {
  case $got in
    z* | *" z"*) return 1 ;;
    *) return 0 ;;
  esac
}

# yash_fallback_read: succeed if got lists what interactive yash read through its fallback rc.
# With no ~/.yashrc, interactive yash loads initialization/default from YASH_LOADPATH, which loads
# initialization/sample; upstream's sample reads no startup file, but Alpine's 2.58.1 package adds
# `. ~/.profile` to it (measured in the shell matrix), so the expected log follows the installed file.
yash_fallback_read() {
  local loadpath
  lab_shell_words
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  loadpath=$("${LAB_SHELL_WORDS[@]}" -c 'printf "%s" "${YASH_LOADPATH-}"' 2>/dev/null) || loadpath=
  if grep -qs '^[[:space:]]*\. ~/\.profile' "$loadpath/initialization/sample"; then
    [ "$got" = profile ]
  else
    [ -z "$got" ]
  fi
}

# zshbin: the path of a zsh binary, found on PATH (a missing zsh fails the test).
zshbin() {
  command -v zsh
}

@test "non-interactive: only .zshenv in zsh, BASH_ENV in bash, nothing in the sh-family shells" {
  trace -c :
  case $family in
    zsh) [ "$got" = zshenv ] ;;
    bash) [ "$got" = bashenv ] ;;
    zsh-sh | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) [ -z "$got" ] ;;
    *) false ;;
  esac
}

@test "interactive: .zshenv then .zshrc in zsh, ENV in the sh family, .bashrc in bash" {
  trace -i -c :
  case $family in
    zsh) [ "$got" = "zshenv zshrc" ] ;;
    bash) [ "$got" = bashrc ] ;;
    zsh-sh | bash-posix | dash | busybox | mksh | ksh93) [ "$got" = envfile ] ;;
    yash) yash_fallback_read ;;
    posh) [ -z "$got" ] ;;
    *) false ;;
  esac
}

@test "login but not interactive: .zprofile and .zlogin, but no .zshrc and no .zlogout" {
  trace -l -c :
  case $family in
    zsh) [ "$got" = "zshenv zprofile zlogin" ] ;;
    bash) [ "$got" = "bash_profile bashenv" ] ;;
    zsh-sh | bash-posix | dash | busybox | mksh | ksh93 | posh) [ "$got" = profile ] ;;
    yash) [ -z "$got" ] ;;
    *) false ;;
  esac
}

@test "login and interactive: the full zsh order, with .zlogout last" {
  trace -l -i -c :
  case $family in
    zsh) [ "$got" = "zshenv zprofile zshrc zlogin zlogout" ] ;;
    zsh-sh) [ "$got" = "profile envfile zlogout" ] ;;
    bash) [ "$got" = bash_profile ] ;;
    bash-posix | dash | busybox | mksh | ksh93) [ "$got" = "profile envfile" ] ;;
    yash) yash_fallback_read ;;
    posh) [ "$got" = profile ] ;;
    *) false ;;
  esac
}

@test "-f means NO_RCS in zsh and noglob everywhere else, zsh in sh mode included" {
  cd "$BATS_TEST_TMPDIR"
  : >a.txt
  run_lab -f -c 'echo *.txt'
  case $family in
    zsh) [ "$output" = a.txt ] ;;
    zsh-sh | bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) [ "$output" = '*.txt' ] ;;
    *) false ;;
  esac
}

@test "-f skips every user startup file in native zsh" {
  trace -f -l -i -c :
  case $family in
    zsh) [ -z "$got" ] ;;
    zsh-sh) [ "$got" = "profile envfile zlogout" ] ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) no_zsh_files ;;
    *) false ;;
  esac
}

@test "-p (PRIVILEGED) skips the user startup files, and upstream zsh still reads .zlogout" {
  trace -p -l -i -c :
  case $family in
    zsh | zsh-sh)
      # Apple's /bin/zsh 5.9 (measured 2026-11-28) reads no .zlogout here; upstream 5.9 source and builds do.
      system=$(uname -s)
      interpreter=$(command -v "${LAB_SHELL%% *}")
      if [ "$system" = Darwin ] && [ "$interpreter" = /bin/zsh ]; then
        [ -z "$got" ]
      else
        [ "$got" = zlogout ]
      fi
      ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) no_zsh_files ;;
    *) false ;;
  esac
}

@test "ZDOTDIR moves the five zsh files, and sh mode ignores it" {
  ZDOTDIR="$HOME/zd"
  export ZDOTDIR
  trace -l -i -c :
  case $family in
    zsh) [ "$got" = "zd-zshenv zd-zprofile zd-zshrc zd-zlogin zd-zlogout" ] ;;
    zsh-sh) [ "$got" = "profile envfile zlogout" ] ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) no_zsh_files ;;
    *) false ;;
  esac
}

@test "ZDOTDIR assigned in .zshenv redirects every later file, even unexported" {
  # shellcheck disable=SC2016 # $LOG is expanded by the shell that reads the file
  printf 'printf "%%s\\n" zshenv >>"$LOG"\nZDOTDIR=%s\n' "$HOME/zd" >"$HOME/.zshenv"
  trace -l -i -c :
  case $family in
    zsh) [ "$got" = "zshenv zd-zprofile zd-zshrc zd-zlogin zd-zlogout" ] ;;
    zsh-sh) [ "$got" = "profile envfile zlogout" ] ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) no_zsh_files ;;
    *) false ;;
  esac
}

@test "unsetopt rcs in .zshenv stops every later file, .zlogout included" {
  # shellcheck disable=SC2016 # $LOG is expanded by the shell that reads the file
  printf 'printf "%%s\\n" zshenv >>"$LOG"\nunsetopt rcs\n' >"$HOME/.zshenv"
  trace -l -i -c :
  case $family in
    zsh) [ "$got" = zshenv ] ;;
    zsh-sh) [ "$got" = "profile envfile zlogout" ] ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) no_zsh_files ;;
    *) false ;;
  esac
}

@test "unsetopt rcs in .zprofile stops .zshrc, .zlogin, and .zlogout" {
  # shellcheck disable=SC2016 # $LOG is expanded by the shell that reads the file
  printf 'printf "%%s\\n" zprofile >>"$LOG"\nunsetopt rcs\n' >"$HOME/.zprofile"
  trace -l -i -c :
  case $family in
    zsh) [ "$got" = "zshenv zprofile" ] ;;
    zsh-sh) [ "$got" = "profile envfile zlogout" ] ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) no_zsh_files ;;
    *) false ;;
  esac
}

@test "unsetopt globalrcs does not hide the user's own files" {
  # shellcheck disable=SC2016 # $LOG is expanded by the shell that reads the file
  printf 'printf "%%s\\n" zshenv >>"$LOG"\nsetopt noglobalrcs\n' >"$HOME/.zshenv"
  trace -l -i -c :
  case $family in
    zsh) [ "$got" = "zshenv zprofile zshrc zlogin zlogout" ] ;;
    zsh-sh) [ "$got" = "profile envfile zlogout" ] ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) no_zsh_files ;;
    *) false ;;
  esac
}

@test "exec replaces the shell, so .zlogout is never read" {
  trace -l -i -c 'exec env true'
  case $family in
    zsh) [ "$got" = "zshenv zprofile zshrc zlogin" ] ;;
    zsh-sh) [ "$got" = "profile envfile" ] ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) no_zsh_files ;;
    *) false ;;
  esac
}

@test "ENV is parameter-expanded, not tilde-expanded, before it is read" {
  ENV=\$HOME/envfile
  trace -i -c :
  case $family in
    zsh) [ "$got" = "zshenv zshrc" ] ;;
    bash) [ "$got" = bashrc ] ;;
    zsh-sh | bash-posix | dash | busybox | ksh93) [ "$got" = envfile ] ;;
    yash) yash_fallback_read ;;
    posh) [ -z "$got" ] ;;
    mksh) no_zsh_files ;;
    *) false ;;
  esac
  ENV=\~/envfile
  trace -i -c :
  case $family in
    zsh-sh | dash | busybox) [ -z "$got" ] ;;
    bash-posix) [ -z "$got" ] || [ "$got" = envfile ] ;; # bash 3.2 as sh expands the tilde, measured
    zsh) [ "$got" = "zshenv zshrc" ] ;;
    bash) [ "$got" = bashrc ] ;;
    yash) yash_fallback_read ;;
    posh) [ -z "$got" ] ;;
    ksh93 | mksh) no_zsh_files ;;
    *) false ;;
  esac
}

@test "a leading dash in argv[0] makes zsh a login shell, and only zsh honors ARGV0" {
  inner="$BATS_TEST_TMPDIR/inner"
  : >"$inner"
  interpreter=$(zshbin)
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c 'LOG=$1 ARGV0=-zsh "$0" -c :' "$interpreter" "$inner"
  startup_log=$(tr '\n' ' ' <"$inner")
  startup_log=${startup_log% }
  case $family in
    zsh | zsh-sh) [ "$startup_log" = "zshenv zprofile zlogin" ] ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) [ "$startup_log" = zshenv ] ;;
    *) false ;;
  esac
}

@test "zsh invoked as sh, ksh, or bash reads .profile, invoked as zsh reads the zsh files" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  interpreter=$(zshbin)
  for name in sh ksh bash zsh; do
    ln -s "$interpreter" "$BATS_TEST_TMPDIR/bin/$name"
    inner="$BATS_TEST_TMPDIR/inner-$name"
    : >"$inner"
    # shellcheck disable=SC2016 # expand the variables in the shell under test
    run_lab_c 'LOG=$2 "$1" -l -c :' x "$BATS_TEST_TMPDIR/bin/$name" "$inner"
    [ "$status" -eq 0 ]
    startup_log=$(tr '\n' ' ' <"$inner")
    startup_log=${startup_log% }
    case $name in
      sh | ksh | bash) [ "$startup_log" = profile ] ;;
      zsh) [ "$startup_log" = "zshenv zprofile zlogin" ] ;;
      *) false ;;
    esac
  done
}

@test "a compiled .zwc is used when it is not older than the source, and alone if the source is gone" {
  case $family in
    zsh)
      file="$HOME/.zshrc"
      flags=(-i -c :)
      first=zshenv
      ;;
    zsh-sh)
      file="$HOME/.profile"
      flags=(-l -c :)
      first=
      ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh)
      run_lab_c 'command -v zcompile >/dev/null 2>&1 || echo missing'
      [ "$output" = missing ]
      return 0
      ;;
    *) false ;;
  esac
  # shellcheck disable=SC2016 # $LOG is expanded by the shell that reads the file
  printf 'printf "%%s\\n" OLD >>"$LOG"\n' >"$file"
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c 'zcompile "$1"' x "$file"
  [ "$status" -eq 0 ]
  [ -f "$file.zwc" ]
  # shellcheck disable=SC2016 # $LOG is expanded by the shell that reads the file
  printf 'printf "%%s\\n" NEW >>"$LOG"\n' >"$file"
  touch -t 202001010000 "$file"
  touch -t 202101010000 "$file.zwc"
  trace "${flags[@]}"
  [ "$got" = "${first:+$first }OLD" ]
  touch -t 202201010000 "$file"
  trace "${flags[@]}"
  [ "$got" = "${first:+$first }NEW" ]
  touch -t 202101010000 "$file"
  trace "${flags[@]}"
  [ "$got" = "${first:+$first }OLD" ]
  rm "$file"
  trace "${flags[@]}"
  [ "$got" = "${first:+$first }OLD" ]
}

@test "-o sourcetrace names each startup file as it is read, in zsh only" {
  case $family in
    zsh)
      run_lab -o sourcetrace -l -i -c :
      [ "$status" -eq 0 ]
      # line number of the first sourcetrace line naming each file; empty if absent, which fails -lt
      prev=0
      for name in zshenv zprofile zshrc zlogin zlogout; do
        traced=$(printf '%s\n' "$output" | grep -n -F "$HOME/.$name:1> <sourcetrace>")
        lineno=${traced%%:*}
        [ "$lineno" -gt "$prev" ]
        prev=$lineno
      done
      ;;
    zsh-sh)
      run_lab -o sourcetrace -l -i -c :
      [ "$status" -eq 0 ]
      count=$(printf '%s\n' "$output" | grep -c -x -F '+ <sourcetrace>')
      [ "$count" -ge 3 ]
      case $output in
        *"$HOME"*) false ;;
        *) true ;;
      esac
      ;;
    bash | bash-posix | dash | mksh | ksh93 | yash | posh)
      run_lab -o sourcetrace -c 'echo ran'
      [ "$status" -ne 0 ]
      [[ $output != *ran* ]]
      ;;
    # BusyBox ash 1.37 rejects the option and never runs the command, but exits 0 (measured in both images).
    busybox)
      run_lab -o sourcetrace -c 'echo ran'
      [ "$status" -eq 0 ]
      [[ $output == *"illegal option -o sourcetrace"* ]]
      [[ $output != *ran* ]]
      ;;
    *) false ;;
  esac
}

@test "zsh/zprof reports a function that ran during startup, in zsh only" {
  case $family in
    zsh) file="$HOME/.zshrc" ;;
    zsh-sh) file="$HOME/.profile" ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh)
      run_lab_c 'command -v zprof >/dev/null 2>&1 || echo missing'
      [ "$output" = missing ]
      return 0
      ;;
    *) false ;;
  esac
  cat >"$file" <<'RC'
zmodload zsh/zprof
startup_work() { :; }
startup_work
startup_work
zprof
RC
  if [ "$family" = zsh ]; then
    run_lab -i -c :
  else
    run_lab -l -c :
  fi
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -E -q '^ *1\) +2 .*startup_work$'
}

@test "ZDOTDIR assigned in .zshrc moves .zlogin and .zlogout but not the file that set it" {
  # shellcheck disable=SC2016 # $LOG is expanded by the shell that reads the file
  printf 'printf "%%s\\n" zshrc >>"$LOG"\nZDOTDIR=%s\n' "$HOME/zd" >"$HOME/.zshrc"
  trace -l -i -c :
  case $family in
    zsh) [ "$got" = "zshenv zprofile zshrc zd-zlogin zd-zlogout" ] ;;
    zsh-sh) [ "$got" = "profile envfile zlogout" ] ;;
    bash | bash-posix | dash | busybox | mksh | ksh93 | yash | posh) no_zsh_files ;;
    *) false ;;
  esac
}
