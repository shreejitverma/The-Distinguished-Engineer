#!/usr/bin/env bats
# Tests for Writing bash Completions.
# Interactive tests start the shell under test on a pseudo-terminal (comp_pty through
# comp_probe.sh) and type at it, because programmable completion runs only inside Readline.
# Non-interactive tests use `compgen`, which works in any bash without a terminal.
# Only bash has `complete` and `compgen`; the other families assert their own absence or, for
# yash, its different `complete` built-in.

# shellcheck disable=SC2016,SC2030,SC2031 # run_lab_c code is single-quoted for the shell under test, and bats sets $status inside each test's own subshell

setup_file() {
  "${CC:-cc}" -O2 -Wall -Wextra -Werror "${BATS_TEST_DIRNAME}/comp_pty.c" -o "${BATS_FILE_TMPDIR}/comp_pty"
}

setup() {
  load ../lib/lab
  WRAPPER="${BATS_TEST_DIRNAME}/comp_probe.sh"
  PROBE="${BATS_FILE_TMPDIR}/comp_pty"
  export PROBE
  lab_shell_words
  FAMILY=$(lab_shell_family)
  VERSION=$(lab_shell_version)
  if [ "${FAMILY}" = bash ]; then
    set_comp_vars
  fi
}

# bash_ge MAJOR MINOR: true when the bash under test is that release or newer.
bash_ge() {
  local major minor
  major=${VERSION%%.*}
  minor=${VERSION#*.}
  minor=${minor%%[!0-9]*}
  [ "${major}" -gt "$1" ] || { [ "${major}" -eq "$1" ] && [ "${minor}" -ge "$2" ]; }
}

# set_comp_vars: set CV_<type>_<key> to the "type=T key=K" text the probe logs for that pair.
# COMP_TYPE and COMP_KEY exist from bash 4.0; before that the probe logs "unset".
set_comp_vars() {
  if bash_ge 4 0; then
    CV_9_9='type=9 key=9'
    CV_63_9='type=63 key=9'
    CV_33_9='type=33 key=9'
    CV_42_42='type=42 key=42'
  else
    CV_9_9='type=unset key=unset'
    CV_63_9=${CV_9_9}
    CV_33_9=${CV_9_9}
    CV_42_42=${CV_9_9}
  fi
}

# probe CASE: run one comp_probe.sh scenario with the shell under test as the interactive shell.
probe() {
  run_lab "${WRAPPER}" "$1" "${LAB_SHELL_WORDS[@]}"
  [ "${status}" -eq 0 ]
  has_line 'READY: 1'
}

# has_line TEXT: true when one output line is exactly TEXT.
has_line() {
  local l
  for l in "${lines[@]}"; do
    [ "${l}" = "$1" ] && return 0
  done
  return 1
}

# count_lines PREFIX: set COUNT to how many output lines start with PREFIX.
count_lines() {
  local l
  COUNT=0
  for l in "${lines[@]}"; do
    case ${l} in
      "$1"*) COUNT=$((COUNT + 1)) ;;
      *) ;;
    esac
  done
}

# screen_has TEXT: true when a SCREEN line contains TEXT.
screen_has() {
  local l
  for l in "${lines[@]}"; do
    [[ ${l} == SCREEN:*"$1"* ]] && return 0
  done
  return 1
}

# no_programmable_completion: the shell under test has no bash-style `complete` builtin.
no_programmable_completion() {
  run_lab_c 'complete -W "a b" probe_target'
  [ "${status}" -ne 0 ]
}

# ---------------------------------------------------------------------------------------------
# Interactive: what the engine hands to a completion function
# ---------------------------------------------------------------------------------------------

@test "a completion function receives the command, the word before the cursor and the previous word" {
  case ${FAMILY} in
    bash)
      probe demo-basic
      has_line "LOG: args=<demo><bu><demo> point=7 cword=1 ${CV_9_9} line=<demo bu> words=<demo bu>"
      has_line 'OUT: ran 1 args: <build>'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "a second consecutive Tab lists the candidates and sets COMP_TYPE to 63" {
  case ${FAMILY} in
    bash)
      probe demo-double-tab
      count_lines 'LOG: '
      [ "${COUNT}" -eq 2 ]
      has_line "LOG: args=<demo><--ver><demo> point=10 cword=1 ${CV_9_9} line=<demo --ver> words=<demo --ver>"
      has_line "LOG: args=<demo><--ver><demo> point=10 cword=1 ${CV_63_9} line=<demo --ver> words=<demo --ver>"
      screen_has '--verbose  --version'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "COMP_TYPE is 63 for possible-completions, 37 for menu-complete, 33 for show-all-if-ambiguous and 42 for insert-completions" {
  case ${FAMILY} in
    bash)
      probe types
      types=''
      for l in "${lines[@]}"; do
        case ${l} in
          'LOG: '*)
            t=${l#* type=}
            types="${types}${t%% *} "
            ;;
          *) ;;
        esac
      done
      if bash_ge 4 0; then
        [ "${types}" = '9 63 63 37 ' ]
        has_line "LOG: args=<demo><--ver><demo> point=10 cword=1 type=63 key=63 line=<demo --ver> words=<demo --ver>"
      else
        count_lines 'LOG: '
        [ "${COUNT}" -ge 3 ]
        [[ ${types} != *[0-9]* ]]
      fi
      probe types-show-all
      has_line "LOG: args=<demo><--ver><demo> point=10 cword=1 ${CV_33_9} line=<demo --ver> words=<demo --ver>"
      screen_has '--verbose  --version'
      probe types-insert
      has_line "LOG: args=<demo><--ve><demo> point=9 cword=1 ${CV_42_42} line=<demo --ve> words=<demo --ve>"
      screen_has 'demo --verbose --version '
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "with the cursor inside a word, \$2 is the text before the cursor and COMP_WORDS holds the whole word" {
  case ${FAMILY} in
    bash)
      probe mid-word
      has_line "LOG: args=<demo><--vers><demo> point=11 cword=1 ${CV_9_9} line=<demo --version> words=<demo --version>"
      # the whole match replaces the text before the cursor and the text after it stays
      has_line 'OUT: ran 1 args: <--versionion>'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "a command given as a path finds the compspec of its last component and keeps the path as \$1" {
  case ${FAMILY} in
    bash)
      probe path-command
      has_line "LOG: args=<./demo><--ve><./demo> point=11 cword=1 ${CV_9_9} line=<./demo --ve> words=<./demo --ve>"
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "COMP_WORDBREAKS splits host:po at the colon from bash 4.0, while 3.2 splits COMP_WORDS at blanks only" {
  case ${FAMILY} in
    bash)
      probe colon-default
      has_line 'OUT: ran 1 args: <host:po>'
      if bash_ge 4 0; then
        has_line 'LOG: args=<hcmd><po><:> point=12 cword=3 type=9 key=9 line=<hcmd host:po> words=<hcmd host : po>'
      else
        has_line 'LOG: args=<hcmd><po><hcmd> point=12 cword=1 type=unset key=unset line=<hcmd host:po> words=<hcmd host:po>'
      fi
      probe colon-removed
      has_line "LOG: args=<hcmd><host:po><hcmd> point=12 cword=1 ${CV_9_9} line=<hcmd host:po> words=<hcmd host:po>"
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "-C runs a command with COMP_LINE and COMP_POINT exported, COMP_WORDS unset, and no filtering by bash" {
  case ${FAMILY} in
    bash)
      probe cmd
      T='unset'
      if bash_ge 4 0; then T=9; fi
      has_line "LOG: cmd args=<ccmd><cmdal><ccmd> line=<ccmd cmdal> point=10 words=unset type=${T}"
      has_line 'OUT: ran 1 args: <cmdalpha>'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "-E and -I give completion on an empty line and on the initial word" {
  case ${FAMILY} in
    bash)
      probe empty-initial
      if bash_ge 5 0; then
        count_lines 'LOG: args=<_EmptycmD_><><> '
        [ "${COUNT}" -eq 1 ]
        count_lines 'LOG: args=<_InitialWorD_><dem><dem> '
        [ "${COUNT}" -eq 1 ]
      elif bash_ge 4 1; then
        count_lines 'LOG: args=<_EmptycmD_>'
        [ "${COUNT}" -eq 1 ]
        count_lines 'LOG: args=<_InitialWorD_>'
        [ "${COUNT}" -eq 0 ]
      else
        count_lines 'LOG: '
        [ "${COUNT}" -eq 0 ]
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

# ---------------------------------------------------------------------------------------------
# Interactive: what the engine does with the candidates
# ---------------------------------------------------------------------------------------------

@test "COMPREPLY is not filtered against the word: a function can replace it entirely" {
  case ${FAMILY} in
    bash)
      probe unfiltered
      has_line "LOG: args=<zcmd><a><zcmd> point=6 cword=1 ${CV_9_9} line=<zcmd a> words=<zcmd a>"
      has_line 'OUT: ran 1 args: <zzz>'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "a candidate with a space is inserted unquoted unless -o filenames is set" {
  case ${FAMILY} in
    bash)
      probe quote-none
      has_line 'OUT: ran 2 args: <my> <file>'
      probe quote-filenames
      has_line 'OUT: ran 1 args: <my file>'
      probe quote-noquote
      if bash_ge 4 3; then
        has_line 'OUT: ran 2 args: <my> <file>'
      else
        # complete rejects the unknown -o noquote, so no spec exists and default completion adds nothing
        has_line 'OUT: ran 1 args: <my>'
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "-o nosort keeps the order of the function, otherwise the list is sorted" {
  case ${FAMILY} in
    bash)
      probe nosort-off
      l=$(printf '%s\n' "${lines[@]}" | grep -F 'apple')
      [[ ${l} == *apple*mango*zebra* ]]
      probe nosort-on
      if bash_ge 4 4; then
        l=$(printf '%s\n' "${lines[@]}" | grep -F 'apple')
        [[ ${l} == *zebra*apple*mango* ]]
      else
        # the unknown option makes complete fail, so the files of the directory are listed instead
        if screen_has 'apple'; then false; fi
        screen_has 'zebra.txt'
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "-o default falls back to filename completion when the function returns nothing" {
  case ${FAMILY} in
    bash)
      probe default-off
      has_line 'OUT: ran 1 args: <zeb>'
      probe default-on
      has_line 'OUT: ran 1 args: <zebra.txt>'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "complete -D with a function returning 124 reruns the completion with the compspec it installed" {
  case ${FAMILY} in
    bash)
      probe loader-124
      if bash_ge 4 1; then
        count_lines 'LOG: args=<lazy>'
        [ "${COUNT}" -eq 1 ]
        has_line 'OUT: ran 1 args: <xalpha>'
        has_line 'OUT: ran 1 args: <xbeta>'
      else
        count_lines 'LOG: '
        [ "${COUNT}" -eq 0 ]
        has_line 'OUT: ran 1 args: <xa>'
        has_line 'OUT: ran 1 args: <xb>'
      fi
      probe loader-0
      if bash_ge 4 1; then
        count_lines 'LOG: args=<lazy>'
        [ "${COUNT}" -eq 1 ]
        has_line 'OUT: ran 1 args: <xa>'
        has_line 'OUT: ran 1 args: <xbeta>'
      else
        has_line 'OUT: ran 1 args: <xa>'
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "a default completion that keeps returning 124 is stopped after 33 calls with a warning from bash 5.3, and runs once before" {
  case ${FAMILY} in
    bash)
      probe retry-loop
      if bash_ge 5 3; then
        count_lines 'LOG: '
        [ "${COUNT}" -eq 33 ]
        screen_has 'possible retry loop'
      elif bash_ge 4 1; then
        # Before 5.3 programmable_completions reset only retry, not found, at the top of each pass
        # (bash-5.2 pcomplete.c), so the second pass skipped the -D lookup and the loop ended.
        count_lines 'LOG: '
        [ "${COUNT}" -eq 1 ]
        ! screen_has 'possible retry loop'
      else
        count_lines 'LOG: '
        [ "${COUNT}" -eq 0 ]
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "shopt -u progcomp turns programmable completion off" {
  case ${FAMILY} in
    bash)
      probe progcomp-off
      count_lines 'LOG: '
      [ "${COUNT}" -eq 0 ]
      has_line 'OUT: ran 1 args: <--ve>'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "progcomp_alias makes an alias use the compspec of the command it names, from bash 5.0" {
  case ${FAMILY} in
    bash)
      probe alias-off
      count_lines 'LOG: '
      [ "${COUNT}" -eq 0 ]
      probe alias-on
      if bash_ge 5 0; then
        count_lines 'LOG: '
        [ "${COUNT}" -eq 1 ]
        has_line "LOG: args=<demo><--ve><demo> point=9 cword=1 ${CV_9_9} line=<demo --ve> words=<demo --ve>"
      elif ! bash_ge 4 0; then
        count_lines 'LOG: '
        [ "${COUNT}" -eq 0 ]
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "read -e uses only default completion; read -E, new in bash 5.3, runs programmable completion" {
  case ${FAMILY} in
    bash)
      probe read-e
      count_lines 'LOG: '
      [ "${COUNT}" -eq 0 ]
      has_line 'OUT: got<demo --ve>'
      if bash_ge 5 3; then
        probe read-E
        count_lines 'LOG: '
        [ "${COUNT}" -eq 1 ]
        has_line "LOG: args=<demo><--ve><demo> point=9 cword=1 ${CV_9_9} line=<demo --ve> words=<demo --ve>"
        has_line 'OUT: got<demo --ver>'
      else
        run_lab_c 'read -E x </dev/null'
        [ "${status}" -eq 2 ]
        [[ ${output} == *'-E: invalid option'* ]]
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "a missing completion function prints an error at the Tab and completes nothing" {
  case ${FAMILY} in
    bash)
      probe missing-function
      screen_has "completion: function \`_p_does_not_exist' not found"
      has_line 'OUT: ran 1 args: <a>'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "a completion function runs in the current shell, so a global assignment to IFS leaks into the session" {
  case ${FAMILY} in
    bash)
      probe leak
      has_line 'OUT: IFSLEN1'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

# ---------------------------------------------------------------------------------------------
# Interactive: the demo completion script
# ---------------------------------------------------------------------------------------------

@test "demo-completion.bash completes subcommands, option values and --output= file names" {
  case ${FAMILY} in
    bash)
      probe demo-format
      has_line 'OUT: ran 2 args: <--format> <yaml>'
      probe demo-output
      if bash_ge 4 0; then
        # compopt -o nospace keeps the cursor after the `=`, so the next keys extend the same word
        has_line 'OUT: ran 1 args: <--output=zebra.txt>'
      else
        # no compopt: a space follows the `=`, and 3.2 does not split the word at the `=` either
        has_line 'OUT: ran 2 args: <--output=> <zeb>'
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

# ---------------------------------------------------------------------------------------------
# Non-interactive: compgen and the builtin interface
# ---------------------------------------------------------------------------------------------

@test "compgen -W prints the words that start with the argument and exits 1 when none do" {
  case ${FAMILY} in
    bash)
      run_lab_c 'compgen -W "alpha beta amber" -- a'
      [ "${status}" -eq 0 ]
      [ "${output}" = "$(printf 'alpha\namber')" ]
      run_lab_c 'compgen -W "alpha beta" -- z'
      [ "${status}" -eq 1 ]
      [ -z "${output}" ]
      ;;
    zsh | zsh-sh | busybox | posh | mksh | ksh93 | dash)
      run_lab_c 'command -v compgen'
      [ "${status}" -ne 0 ]
      ;;
    yash)
      run_lab_c 'command -v compgen'
      [ "${status}" -ne 0 ]
      run_lab_c 'command -v complete'
      [ "${status}" -eq 0 ]
      ;;
    *) false ;;
  esac
}

@test "zsh gets complete and compgen only after bashcompinit, and its compgen does not filter outside completion" {
  case ${FAMILY} in
    zsh)
      run_lab_c 'command -v complete >/dev/null 2>&1 || command -v compgen >/dev/null 2>&1'
      [ "${status}" -ne 0 ]
      run_lab_c 'autoload -U +X bashcompinit && bashcompinit; command -v complete; command -v compgen; compgen -W "alpha beta" -- a'
      [ "${status}" -eq 0 ]
      [ "${output}" = "$(printf 'complete\ncompgen\nalpha\nbeta')" ]
      ;;
    zsh-sh | bash | yash | busybox | posh | mksh | ksh93 | dash)
      run_lab_c 'command -v bashcompinit'
      [ "${status}" -ne 0 ]
      ;;
    *) false ;;
  esac
}

@test "compgen -W expands command substitution in the word list, so interpolated data runs as code" {
  case ${FAMILY} in
    bash)
      d=${BATS_TEST_TMPDIR}/inject
      mkdir "${d}"
      run_lab "${BATS_TEST_DIRNAME}/data-probe.bash" interpolated "${d}"
      [ "${status}" -eq 0 ]
      [ "${output}" = 'marker created' ]
      [ -f "${d}/marker" ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "data passed as an array reference or as command output is not expanded a second time" {
  case ${FAMILY} in
    bash)
      d=${BATS_TEST_TMPDIR}/safe-array
      mkdir "${d}"
      run_lab "${BATS_TEST_DIRNAME}/data-probe.bash" array "${d}"
      [ "${status}" -eq 0 ]
      [ "${output}" = "$(printf 'a b\n$(echo pwned >marker)\nno marker')" ]
      d=${BATS_TEST_TMPDIR}/safe-cmd
      mkdir "${d}"
      run_lab "${BATS_TEST_DIRNAME}/data-probe.bash" command-output "${d}"
      [ "${status}" -eq 0 ]
      [ "${output}" = "$(printf 'item one\n$(echo pwned >marker)\nno marker')" ]
      [ ! -e "${d}/marker" ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "COMPREPLY=(\$(compgen -f)) splits a file name at its space, a read loop does not" {
  case ${FAMILY} in
    bash)
      d=${BATS_TEST_TMPDIR}/names
      mkdir "${d}"
      run_lab "${BATS_TEST_DIRNAME}/data-probe.bash" split "${d}"
      [ "${status}" -eq 0 ]
      [ "${output}" = "$(printf 'unquoted 3\nloop 2')" ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "compgen prints file names raw; quoting is done later by Readline" {
  case ${FAMILY} in
    bash)
      d=${BATS_TEST_TMPDIR}/raw
      mkdir "${d}"
      : >"${d}/my file"
      run_lab_c 'cd "$1" && compgen -f -- my' sh "${d}"
      [ "${output}" = 'my file' ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "-X, -P and -S filter and decorate, and -W honors shell quoting in the list" {
  case ${FAMILY} in
    bash)
      run_lab_c 'compgen -X "!*.txt" -W "a.txt b.c c.txt"'
      [ "${output}" = "$(printf 'a.txt\nc.txt')" ]
      run_lab_c 'compgen -X "*.txt" -W "a.txt b.c c.txt"'
      [ "${output}" = 'b.c' ]
      run_lab_c 'compgen -P pre- -S -suf -W "a b"'
      [ "${output}" = "$(printf 'pre-a-suf\npre-b-suf')" ]
      run_lab_c "compgen -W \"'a b' c\""
      [ "${output}" = "$(printf 'a b\nc')" ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "complete -p prints a compspec in a form that can be read back, and compgen works in POSIX mode" {
  case ${FAMILY} in
    bash)
      run_lab_c "complete -W 'a b' -o nospace probe_target; complete -p probe_target"
      [ "${output}" = "complete -o nospace -W 'a b' probe_target" ]
      run_lab_c "complete -W 'a b' probe_target; complete -p probe_target; complete -r probe_target; complete -p probe_target"
      [ "${status}" -eq 1 ]
      [[ ${output} == "complete -W 'a b' probe_target"* ]]
      run_lab_c 'set -o posix; compgen -W "alpha beta" -- a'
      [ "${status}" -eq 0 ]
      [ "${output}" = alpha ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "compopt works only while a completion function runs" {
  case ${FAMILY} in
    bash)
      run_lab_c 'compopt -o nospace'
      if bash_ge 4 0; then
        [ "${status}" -eq 1 ]
        [[ ${output} == *'not currently executing completion function'* ]]
      else
        [ "${status}" -eq 127 ]
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "compgen -V stores the matches in an array instead of printing them, from bash 5.3" {
  case ${FAMILY} in
    bash)
      run_lab_c 'compgen -V out -W "alpha beta amber" -- a; echo "rc=$? n=${#out[@]} first=${out[0]}"'
      if bash_ge 5 3; then
        [ "${output}" = 'rc=0 n=2 first=alpha' ]
      else
        [ "${status}" -eq 0 ]
        [[ ${output} == *'-V: invalid option'* ]]
      fi
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "the default COMP_WORDBREAKS is the 14 characters of bashline.c" {
  case ${FAMILY} in
    bash)
      # shellcheck disable=SC2016 # the expansions belong to the shell under test
      run_lab_c 'want=$(printf " \t\n\"'\''@><=;|&(:x"); want=${want%x}; [ "$COMP_WORDBREAKS" = "$want" ] && echo "same ${#COMP_WORDBREAKS}"'
      [ "${output}" = 'same 14' ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

# gate MAJOR MINOR CODE: CODE succeeds in bash MAJOR.MINOR and later, and fails before.
gate() {
  run_lab_c "$3"
  if bash_ge "$1" "$2"; then
    [ "${status}" -eq 0 ]
  else
    [ "${status}" -ne 0 ]
  fi
}

@test "each completion feature is available from the bash release that introduced it" {
  case ${FAMILY} in
    bash)
      gate 4 0 'type compopt >/dev/null 2>&1'
      gate 4 0 'complete -E -F true'
      gate 4 1 'complete -D -F true'
      gate 5 0 'complete -I -F true'
      gate 4 3 'complete -o noquote -W "a" probe_target'
      gate 4 4 'complete -o nosort -W "a" probe_target'
      gate 5 3 'complete -o fullquote -W "a" probe_target'
      gate 5 3 'compgen -V v -W a'
      gate 4 3 'case $(shopt -p direxpand 2>&1) in *invalid*) exit 1 ;; *) exit 0 ;; esac'
      gate 4 4 'case $(shopt -p complete_fullquote 2>&1) in *invalid*) exit 1 ;; *) exit 0 ;; esac'
      gate 5 0 'case $(shopt -p progcomp_alias 2>&1) in *invalid*) exit 1 ;; *) exit 0 ;; esac'
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) no_programmable_completion ;;
    *) false ;;
  esac
}

@test "outside bash, complete and compgen are absent except for yash, whose complete is a different built-in" {
  case ${FAMILY} in
    bash)
      run_lab_c 'command -v complete && command -v compgen'
      [ "${status}" -eq 0 ]
      [ "${output}" = "$(printf 'complete\ncompgen')" ]
      ;;
    zsh | zsh-sh | busybox | posh | mksh | ksh93 | dash)
      run_lab_c 'command -v complete >/dev/null 2>&1 || command -v compgen >/dev/null 2>&1'
      [ "${status}" -ne 0 ]
      ;;
    yash)
      run_lab_c 'command -v complete'
      [ "${output}" = complete ]
      # yash documents that its complete built-in works only from a completion function
      run_lab_c 'complete -f'
      [ "${status}" -ne 0 ]
      ;;
    *) false ;;
  esac
}
