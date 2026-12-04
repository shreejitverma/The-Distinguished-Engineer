#!/usr/bin/env bats
# Tests for the Bash Lexer and Here Documents note: when a shell reads a here-document body,
# what it stores, and where bash differs from the other shells in the lexer and the reader.
# Scripts whose meaning depends on exact layout (trailing blanks, a continuation between the two
# angle brackets, many operators on one line) are written with printf or awk at run time, so no
# formatter can change them.
# shellcheck disable=SC2016 # script text in single quotes belongs to the shell under test
# shellcheck disable=SC2030,SC2031 # bats run sets output and status in the test shell, not a subshell

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/heredoc-lexer-probe.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
  cd "$BATS_TEST_TMPDIR" || return 1
}

# mkscript NAME LINE...: write a script holding exactly these lines, one per argument.
mkscript() {
  local name=$1
  shift
  printf '%s\n' "$@" >"$BATS_TEST_TMPDIR/$name"
}

# bash_version_ge MAJOR MINOR: succeed when the bash under test is at least that version.
bash_version_ge() {
  local v major minor
  v=$(lab_shell_version)
  major=${v%%.*}
  minor=${v#*.}
  minor=${minor%%.*}
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; }
}

# heredocs_on_one_line N: a script with N here-documents on its first line, then "done".
heredocs_on_one_line() {
  awk -v n="$1" 'BEGIN {
    printf "cat"
    for (i = 1; i <= n; i++) printf " 3<<E%d", i
    print " </dev/null"
    for (i = 1; i <= n; i++) printf "body%d\nE%d\n", i, i
    print "echo done"
  }'
}

# hex STRING: the bytes of STRING as lower-case hex digits, to compare control characters.
hex() {
  # shellcheck disable=SC2312 # a failing od or tr changes the hex string, which the comparison catches
  printf '%s' "$1" | od -An -tx1 | tr -d ' \n'
}

# --- when the body is read and what is kept -----------------------------------------------------

@test "two operators on one line take their bodies in the order the operators appear" {
  run_lab "$PROBE" order
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'first\nsecond')" ]
}

@test "a body is read but not expanded when its command never runs, and expanded when it does" {
  run_lab "$PROBE" lazy
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'unexecuted: marker=absent\nexecuted: marker=present')" ]
}

@test "a body inside a function is stored raw and expanded on every call" {
  run_lab "$PROBE" late
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'x=1\nx=2')" ]
}

@test "quoting any part of the delimiter word turns the body expansion off" {
  run_lab "$PROBE" delims
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' '<<EOF -> expanded' '<<\EOF -> literal' '<<"EOF" -> literal' \
    "<<'EOF' -> literal" '<<E"O"F -> literal' '<<EO\F -> literal')" ]
}

@test "a here-document inside a command substitution inside another body is parsed when the body is expanded" {
  run_lab "$PROBE" nested
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'inner\nouter')" ]
}

@test "a pair of angle brackets inside a comment or a quoted string starts no here-document" {
  mkscript t.sh 'echo c1 # cat <<EOF' 'echo c2' 'echo "q <<EOF"' "echo 'q <<EOF'" 'echo c3'
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' c1 c2 'q <<EOF' 'q <<EOF' c3)" ]
}

@test "digits next to the operator are a file descriptor number, digits after a blank are an argument" {
  mkscript t.sh 'echo 3<<EOF' 'swallowed' 'EOF' 'echo 3 <<EOF' 'swallowed too' 'EOF'
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  [ "$status" -eq 0 ]
  [ "$output" = $'\n3' ]
}

@test "a backslash-newline in an unquoted body joins lines, and the delimiter is not seen right after the join" {
  # shellcheck disable=SC1003 # a backslash before the closing quote is the content under test
  mkscript t.sh 'cat <<EOF' 'a\' 'b' 'EOF' 'cat <<EOF' 'line\' 'EOF' 'still' 'EOF'
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ab lineEOF still)" ]
}

@test "a backslash-newline between the two angle brackets is joined by some shells and rejected by others" {
  # shellcheck disable=SC1003 # a backslash before the closing quote is the content under test
  mkscript t.sh 'cat <\' '<EOF' 'joined' 'EOF'
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  case $(lab_shell_family) in
    bash | dash | busybox | mksh | yash | posh)
      # POSIX.1-2024 XCU 2.2.1: the pair is removed before the input is split into tokens
      [ "$status" -eq 0 ]
      [ "$output" = joined ]
      ;;
    ksh93 | zsh | zsh-sh)
      # ksh93u+ 2012 and ksh93u+m 1.0.10 both report "`<' unexpected"
      [ "$status" -ne 0 ]
      [[ "$output" != *joined* ]]
      ;;
    *) false ;;
  esac
}

# --- the terminator line -------------------------------------------------------------------------

@test "a terminator line with a trailing blank is not a terminator, so the rest of the script is body" {
  mkscript t.sh 'cat <<EOF' 'x' 'EOF ' 'echo after'
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | ksh93 | busybox)
      [ "$status" -eq 0 ]
      [[ "$output" == *"echo after"* ]]
      [[ "$output" != *$'\nafter' ]]
      ;;
    mksh | yash | posh)
      # these shells report an undelimited here-document as a syntax error (POSIX.1-2024 XRAT C.2.7.4)
      [ "$status" -ne 0 ]
      [[ "$output" != *$'\nafter' ]]
      ;;
    *) false ;;
  esac
}

@test "an unterminated here-document is delivered by most shells, warned about by bash 4 and later, rejected by three" {
  mkscript t.sh 'cat <<EOF' 'unterminated body'
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  case $(lab_shell_family) in
    bash)
      [ "$status" -eq 0 ]
      [[ "$output" == *"unterminated body"* ]]
      if bash_version_ge 4 0; then
        [[ "$output" == *"here-document at line "*" delimited by end-of-file (wanted \`EOF')"* ]]
      else
        [[ "$output" != *"delimited by end-of-file"* ]]
      fi
      ;;
    zsh | zsh-sh | dash | ksh93 | busybox)
      [ "$status" -eq 0 ]
      [ "$output" = "unterminated body" ]
      ;;
    mksh | yash | posh)
      [ "$status" -ne 0 ]
      [[ "$output" != *"unterminated body"* ]]
      ;;
    *) false ;;
  esac
}

@test "a delimiter on the last line without a final newline still ends the here-document" {
  printf 'cat <<EOF\nbody\nEOF' >"$BATS_TEST_TMPDIR/t.sh"
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | ksh93 | busybox | mksh | yash | posh)
      [ "$status" -eq 0 ]
      [ "$output" = body ]
      ;;
    *) false ;;
  esac
}

# --- the limit on pending here-documents ----------------------------------------------------------

@test "sixteen operators on one line work except in mksh and posh, and so do thirty-two over two lines" {
  heredocs_on_one_line 16 >"$BATS_TEST_TMPDIR/t16.sh"
  run_lab "$BATS_TEST_TMPDIR/t16.sh"
  case $(lab_shell_family) in
    mksh | posh)
      # both stop at the eleventh pending operator ("too many <<s", "too many <<'s")
      [ "$status" -ne 0 ]
      [[ "$output" == *"too many"* ]]
      [[ "$output" != *done* ]]
      return 0
      ;;
    *) ;;
  esac
  [ "$status" -eq 0 ]
  [ "$output" = "done" ]
  {
    heredocs_on_one_line 16
    heredocs_on_one_line 16
  } >"$BATS_TEST_TMPDIR/t32.sh"
  run_lab "$BATS_TEST_TMPDIR/t32.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'done\ndone')" ]
}

@test "a seventeenth pending here-document stops bash with status 2 and is accepted by shells without a cap" {
  heredocs_on_one_line 17 >"$BATS_TEST_TMPDIR/t17.sh"
  run_lab "$BATS_TEST_TMPDIR/t17.sh"
  case $(lab_shell_family) in
    bash)
      [ "$status" -eq 2 ]
      [[ "$output" == *"maximum here-document count exceeded"* ]]
      [[ "$output" != *done* ]]
      ;;
    mksh | posh)
      [ "$status" -ne 0 ]
      [[ "$output" == *"too many"* ]]
      [[ "$output" != *done* ]]
      ;;
    zsh | zsh-sh | dash | ksh93 | busybox | yash)
      [ "$status" -eq 0 ]
      [ "$output" = "done" ]
      ;;
    *) false ;;
  esac
}

# --- inside a command substitution ---------------------------------------------------------------

@test "a close parenthesis inside a body inside a command substitution is data except in bash 3 and posh" {
  mkscript t.sh 'x=$(cat <<EOF' 'a)b' 'EOF' ')' 'echo "2:[$x]"'
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  case $(lab_shell_family) in
    bash)
      if ! bash_version_ge 4 0; then
        [ "$status" -ne 0 ]
        [[ "$output" != *"2:["* ]]
      else
        [ "$status" -eq 0 ]
        [ "$output" = "2:[a)b]" ]
      fi
      ;;
    posh)
      [ "$status" -ne 0 ]
      [[ "$output" != *"2:["* ]]
      ;;
    zsh | zsh-sh | dash | ksh93 | busybox | mksh | yash)
      [ "$status" -eq 0 ]
      [ "$output" = "2:[a)b]" ]
      ;;
    *) false ;;
  esac
}

@test "a delimiter glued to the closing parenthesis of a command substitution is accepted by bash and the Korn shells" {
  mkscript t.sh 'x=$(cat <<EOF' 'hi' 'EOF)' 'echo "1:[$x]"'
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  case $(lab_shell_family) in
    bash)
      [ "$status" -eq 0 ]
      [[ "$output" == *"1:[hi]" ]]
      if bash_version_ge 5 0; then
        # bash 5.1 and later still accept it but say so (make_here_document, internal_warning)
        [[ "$output" == *"here-document at line "*" delimited by end-of-file (wanted \`EOF')"* ]]
      fi
      if ! bash_version_ge 4 0; then
        [ "$output" = "1:[hi]" ]
      fi
      ;;
    ksh93 | mksh | posh)
      [ "$status" -eq 0 ]
      [ "$output" = "1:[hi]" ]
      ;;
    dash | busybox | zsh | zsh-sh | yash)
      [ "$status" -ne 0 ]
      [[ "$output" != *"1:["* ]]
      ;;
    *) false ;;
  esac
}

# --- bytes the lexer treats as special -----------------------------------------------------------

@test "a 0x01 byte in an unquoted body is lost by bash before 5.0 and kept everywhere else" {
  printf 'cat <<EOF\na\001b\177c\nEOF\n' >"$BATS_TEST_TMPDIR/unquoted.sh"
  printf 'cat <<'"'"'EOF'"'"'\na\001b\177c\nEOF\n' >"$BATS_TEST_TMPDIR/quoted.sh"
  run_lab "$BATS_TEST_TMPDIR/quoted.sh"
  [ "$status" -eq 0 ]
  got=$(hex "$output")
  [ "$got" = 6101627f63 ]
  run_lab "$BATS_TEST_TMPDIR/unquoted.sh"
  [ "$status" -eq 0 ]
  got=$(hex "$output")
  family=$(lab_shell_family)
  if [ "$family" = bash ] && ! bash_version_ge 5 0; then
    # 0x01 is CTLESC inside bash; before 5.0 read_a_line did not protect it, so expansion ate it
    [ "$got" = 61627f63 ]
  else
    [ "$got" = 6101627f63 ]
  fi
}

# --- aliases and the line buffer ------------------------------------------------------------------

@test "a here-document written inside an alias value is read from the alias text only by bash 5.3 and later" {
  mkscript t.sh 'shopt -s expand_aliases 2>/dev/null' "alias hd='cat <<EOF" 'inside alias' 'EOF' "'" 'hd' 'echo after'
  run_lab "$BATS_TEST_TMPDIR/t.sh"
  case $(lab_shell_family) in
    bash)
      if bash_version_ge 5 3; then
        [ "$status" -eq 0 ]
        [ "$output" = "$(printf 'inside alias\nafter')" ]
      else
        # the alias text after the operator runs as commands, so the script ends with "EOF: command not found"
        [ "$status" -ne 0 ]
        [[ "$output" != *$'inside alias\nafter' ]]
        [[ "$output" != "inside alias"* ]]
      fi
      ;;
    zsh | zsh-sh | dash | ksh93 | busybox | mksh | yash)
      [ "$status" -eq 0 ]
      [ "$output" = "$(printf 'inside alias\nafter')" ]
      ;;
    posh)
      # posh 0.14.1 has no alias builtin, so the alias never exists
      [ "$status" -eq 0 ]
      [[ "$output" != *"inside alias"* ]]
      [[ "$output" == *after ]]
      ;;
    *) false ;;
  esac
}

@test "a script on standard input is not read ahead of the command that shares the descriptor, except by dash before 0.5.13 and BusyBox ash" {
  local family dash_0513=no
  family=$(lab_shell_family)
  if [ "$family" = dash ]; then
    # dash has no version variable; v0.5.13 is the first tag with both "input: Read standard input
    # byte-wise" (5f094d0) and "parser: Add dollar single quote" (776424a), so $'...' marks the release.
    # set -o pipefail does not: Debian's 0.5.12-12 has it and still reads ahead.
    # shellcheck disable=SC2016 # the $'...' belongs to the shell under test
    run_lab_c 'printf %s $'\''\x41'\'''
    if [ "$output" = A ]; then dash_0513=yes; fi
  fi
  printf 'cat\nHELLO\n' >"$BATS_TEST_TMPDIR/stdin.txt"
  run_lab <"$BATS_TEST_TMPDIR/stdin.txt"
  case $family in
    bash | zsh | zsh-sh | ksh93 | mksh | yash | posh)
      [ "$status" -eq 0 ]
      [ "$output" = HELLO ]
      ;;
    dash)
      if [ "$dash_0513" = yes ]; then
        # 0.5.13 reads a pipe byte-wise (or with tee(2)) and seeks back on a file, so cat gets HELLO
        [ "$status" -eq 0 ]
        [ "$output" = HELLO ]
      else
        # dash 0.5.12 and earlier buffered the next line, so cat found EOF and HELLO ran as a command
        [ "$status" -ne 0 ]
        [[ "$output" == *"HELLO"*"not found"* ]]
      fi
      ;;
    busybox)
      # BusyBox ash buffered the next line, so cat found end of input and the line ran as a command
      [ "$status" -ne 0 ]
      [[ "$output" == *"HELLO"*"not found"* ]]
      ;;
    *) false ;;
  esac
}

# --- how the body reaches the command --------------------------------------------------------------

@test "bash 5.1 and later hand a small body over on a pipe and anything above pipe capacity on a file" {
  mkscript small.sh 'if [ -p /dev/stdin ]; then echo pipe; else echo file; fi <<EOF' 'hello' 'EOF'
  {
    echo 'wc -c <<EOF | tr -d " "'
    awk 'BEGIN { for (i = 0; i < 16384; i++) print "012345678901234567890123456789012345678901234567890123456789012" }'
    echo EOF
  } >"$BATS_TEST_TMPDIR/big-count.sh"
  {
    echo 'if [ -p /dev/stdin ]; then echo pipe; else echo file; fi <<EOF'
    awk 'BEGIN { for (i = 0; i < 16384; i++) print "012345678901234567890123456789012345678901234567890123456789012" }'
    echo EOF
  } >"$BATS_TEST_TMPDIR/big.sh"
  run_lab "$BATS_TEST_TMPDIR/big-count.sh"
  [ "$status" -eq 0 ]
  [ "$output" = 1048576 ]
  run_lab "$BATS_TEST_TMPDIR/small.sh"
  [ "$status" -eq 0 ]
  small=$output
  run_lab "$BATS_TEST_TMPDIR/big.sh"
  [ "$status" -eq 0 ]
  big=$output
  case $(lab_shell_family) in
    bash)
      if bash_version_ge 5 1; then
        [ "$small" = pipe ]
      else
        [ "$small" = file ]
      fi
      [ "$big" = file ]
      ;;
    zsh | zsh-sh | ksh93 | mksh | posh)
      [ "$small" = file ]
      [ "$big" = file ]
      ;;
    yash)
      [ "$small" = pipe ]
      [ "$big" = file ]
      ;;
    dash | busybox)
      [ "$small" = pipe ]
      ;;
    *) false ;;
  esac
}

@test "BASH_COMPAT=50 sends a small body of bash 5.2 and later through a temporary file instead of a pipe" {
  mkscript small.sh 'if [ -p /dev/stdin ]; then echo pipe; else echo file; fi <<EOF' 'hello' 'EOF'
  export BASH_COMPAT=50
  run_lab "$BATS_TEST_TMPDIR/small.sh"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      if bash_version_ge 5 1 && ! bash_version_ge 5 2; then
        # 5.1 introduced the pipe but has no compatibility check yet; that arrived in 5.2
        [ "$output" = pipe ]
      elif bash_version_ge 4 4 && ! bash_version_ge 5 0; then
        # 4.4 reads BASH_COMPAT from the initial environment and warns that 50 > 44 before using a file
        [[ "$output" == *"compatibility value out of range"$'\n'file ]]
      else
        [ "$output" = file ]
      fi
      ;;
    zsh | zsh-sh | ksh93 | mksh | posh)
      [ "$output" = file ]
      ;;
    yash | dash | busybox)
      [ "$output" = pipe ]
      ;;
    *) false ;;
  esac
}
