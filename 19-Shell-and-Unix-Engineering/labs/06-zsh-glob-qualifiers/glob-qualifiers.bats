#!/usr/bin/env bats
# Zsh glob qualifiers: what each qualifier selects, orders, and runs, and what every other shell does instead.
# Every test expands patterns inside the tree that fixture.sh builds, through expand.sh or inline code,
# under the shell the matrix selects (LAB_SHELL).
# zsh is the only family that implements qualifiers; every other family is asserted to lack them.

# shellcheck disable=SC2016 # single-quoted strings are code for the shell under test, not for bats

setup() {
  load ../lib/lab
  # Byte order, so the default name sort is the same in every image.
  export LC_ALL=C
  FIXTURE="$BATS_TEST_DIRNAME/fixture.sh"
  EXPAND="$BATS_TEST_DIRNAME/expand.sh"
  DEMO="$BATS_TEST_DIRNAME/demo.sh"
  FX="$BATS_TEST_TMPDIR/fx"
  mkdir "$FX"
  run_lab "$FIXTURE" "$FX"
  [ "$status" -eq 0 ]
}

# expand PATTERN [SETUP]: run expand.sh, which prints the words the pattern expands to, one per line.
expand() {
  run_lab "$EXPAND" "$FX" "$@"
}

# expect_words WORD...: the captured output is exactly these lines.
expect_words() {
  local want
  want=$(printf '%s\n' "$@")
  [ "$output" = "$want" ]
}

# count_words: print how many lines the captured output has.
count_words() {
  printf '%s\n' "$output" | grep -c ''
}

# has_word WORD: the captured output has WORD as one whole line.
has_word() {
  printf '%s\n' "$output" | grep -Fxq -- "$1"
}

# assert_no_qualifiers: what each family that lacks qualifiers does with the simplest one, `k*(.)`.
# The parenthesis after a word is a syntax error in POSIX shells and in bash outside extglob.
# ksh93 and mksh read it as the ksh pattern `*(pattern-list)`, match nothing, and keep the word.
assert_no_qualifiers() {
  expand 'k*(.)'
  case $(lab_shell_family) in
    zsh-sh | bash | dash | yash | busybox | posh)
      [ "$status" -ne 0 ]
      if has_word k0; then
        false
      fi
      ;;
    mksh | ksh93)
      [ "$status" -eq 0 ]
      [ "$output" = 'k*(.)' ]
      ;;
    *) false ;;
  esac
}

# other_shells: the arm every test takes outside native zsh; an unknown family fails loudly.
other_shells() {
  case $(lab_shell_family) in
    zsh-sh | bash | dash | yash | busybox | posh | mksh | ksh93) assert_no_qualifiers ;;
    *) false ;;
  esac
}

@test "a parenthesised qualifier list after a word is expanded only by native zsh" {
  expand 'k*(.)'
  case $(lab_shell_family) in
    zsh)
      [ "$status" -eq 0 ]
      expect_words k0 k1 k1024 k1025
      ;;
    *) other_shells ;;
  esac
}

@test "file type letters select by lstat mode and a dash switches to the link target" {
  case $(lab_shell_family) in
    zsh)
      expand '*(/)'
      expect_words empty full nested
      expand '*(-/)'
      expect_words dlink empty full nested
      expand '*(@)'
      expect_words big dangling dlink lnk
      expand '*(-@)'
      expect_words dangling
      expand '*(p)'
      expect_words fifo
      expand '*(*)'
      expect_words run.sh
      expand '*(-.)'
      has_word lnk
      has_word big
      if has_word dlink || has_word dangling; then
        false
      fi
      ;;
    *) other_shells ;;
  esac
}

@test "F selects non-empty directories and its negation also selects every non-directory" {
  case $(lab_shell_family) in
    zsh)
      expand '*(F)'
      expect_words full nested
      expand '*(/^F)'
      expect_words empty
      expand '*(^F)'
      has_word empty
      has_word k0
      if has_word full || has_word nested; then
        false
      fi
      ;;
    *) other_shells ;;
  esac
}

@test "r R w W x X test the mode bits of the file, not access(2)" {
  case $(lab_shell_family) in
    zsh)
      # odd004 has mode 004: world-readable, and the owner has no read bit.
      expand '*(.R)'
      has_word odd004
      if has_word priv; then
        false
      fi
      expand '*(.r)'
      has_word priv
      if has_word odd004; then
        false
      fi
      expand '*(.W)'
      expect_words ww
      ;;
    *) other_shells ;;
  esac
}

@test "f takes an octal mode or a chmod-style spec and matches exact, at-least, or absent bits" {
  case $(lab_shell_family) in
    zsh)
      expand '*(f600)'
      expect_words priv
      expand '*(.f75?)'
      expect_words run.sh
      expand '*(.f:u+x:)'
      expect_words run.sh
      expand 'p*(f:u=rw,go-rwx:)'
      expect_words priv
      expand 'o*(f+004)'
      expect_words odd004
      ;;
    *) other_shells ;;
  esac
}

@test "L compares bytes, and a size unit rounds the file size up before comparing" {
  case $(lab_shell_family) in
    zsh)
      expand 'k*(.L0)'
      expect_words k0
      expand 'k*(.L+1)'
      expect_words k1024 k1025
      expand 'k*(.Lk1)'
      expect_words k1 k1024
      expand 'k*(.Lk-1)'
      expect_words k0
      expand 'k*(.Lk+1)'
      expect_words k1025
      expand 'k*(.Lp1)'
      expect_words k1
      ;;
    *) other_shells ;;
  esac
}

@test "o sorts ascending, O descending, and a bracketed subscript picks from the sorted list" {
  case $(lab_shell_family) in
    zsh)
      expand 'k*(.oL)'
      expect_words k0 k1 k1024 k1025
      expand 'k*(.OL)'
      expect_words k1025 k1024 k1 k0
      expand 'k*(.OL[1])'
      expect_words k1025
      expand 'k*(.oL[1,2])'
      expect_words k0 k1
      expand 'k*(.OL[2,-1])'
      expect_words k1024 k1 k0
      expand 'm*(om)'
      expect_words m3 m2 m1
      expand 'm*(Om[1])'
      expect_words m1
      ;;
    *) other_shells ;;
  esac
}

@test "a lone n is the numeric-sort flag and On is a descending name sort" {
  case $(lab_shell_family) in
    zsh)
      expand 'a*'
      expect_words a10 a2 a9
      expand 'a*(n)'
      expect_words a2 a9 a10
      expand 'a*(On)'
      expect_words a9 a2 a10
      expand 'a*(nOn)'
      expect_words a10 a9 a2
      ;;
    *) other_shells ;;
  esac
}

@test "od puts files in subdirectories first and leaves ties to the next sort key" {
  case $(lab_shell_family) in
    zsh)
      expand '**/[dkx]*(.odon)'
      expect_words full/x nested/inner/deep.txt k0 k1 k1024 k1025
      expand '**/[dkx]*(.Odon)'
      expect_words k0 k1 k1024 k1025 full/x nested/inner/deep.txt
      ;;
    *) other_shells ;;
  esac
}

@test "a dash before the sort key orders by the link target, not the link" {
  case $(lab_shell_family) in
    zsh)
      # big is a symlink to k1025, so its own size is 4 bytes and its target is 1025 bytes.
      expand '(k1024|big)(oL)'
      expect_words big k1024
      expand '(k1024|big)(-oL)'
      expect_words k1024 big
      ;;
    *) other_shells ;;
  esac
}

@test "time qualifiers count whole units of age and m-1 means modified within the last day" {
  case $(lab_shell_family) in
    zsh)
      expand 'm*(.m+30)'
      expect_words m1 m2 m3
      expand 'm*(.m-365N)'
      [ "$status" -eq 0 ]
      [ -z "$output" ]
      expand 'fresh(.m-1)'
      expect_words fresh
      expand 'fresh(.mh-1)'
      expect_words fresh
      expand 'm1(.m+365)'
      expect_words m1
      ;;
    *) other_shells ;;
  esac
}

@test "qualifier sets are ORed with a comma and the qualifiers inside one set are ANDed" {
  case $(lab_shell_family) in
    zsh)
      expand '*(.W,@)'
      expect_words big dangling dlink lnk ww
      expand 'k*(.L+0^L+1)'
      expect_words k1
      ;;
    *) other_shells ;;
  esac
}

@test "e runs shell code in the current shell for every candidate, accepted or not" {
  case $(lab_shell_family) in
    zsh)
      run_lab_c 'cd "$1" || exit 9; n=0; eval "set -- $2" || exit 1; echo "n=$n args=$#"' x "$FX" \
        "k*(e:'((n++)); false':N)"
      [ "$status" -eq 0 ]
      [ "$output" = "n=4 args=0" ]
      expand "k*(.e:'(( \${#REPLY} > 2 ))':)"
      expect_words k1024 k1025
      expand "k0(e:'[[ \$zsh_eval_context[-1] = globqual ]]':)"
      expect_words k0
      ;;
    *) other_shells ;;
  esac
}

@test "e can rewrite REPLY or set reply, and +func is the same test with a function name" {
  case $(lab_shell_family) in
    zsh)
      expand "k0(e:'reply=(\$REPLY{1,2})':)"
      expect_words k01 k02
      expand 'k*(+ev)' 'ev() { [[ $REPLY = k1* ]]; }'
      expect_words k1 k1024 k1025
      ;;
    *) other_shells ;;
  esac
}

@test "oe sorts by the REPLY the code leaves behind, and at most twelve sort keys are allowed" {
  case $(lab_shell_family) in
    zsh)
      expand "k*(.oe:'REPLY=\${#REPLY}':on)"
      expect_words k0 k1 k1024 k1025
      expand "k*(.Oe:'REPLY=\${#REPLY}':On)"
      expect_words k1025 k1024 k1 k0
      keys=''
      i=0
      while [ "$i" -lt 12 ]; do
        keys="${keys}oe:'REPLY=a':"
        i=$((i + 1))
      done
      expand "k*(.${keys})"
      [ "$status" -eq 0 ]
      n=$(count_words)
      [ "$n" -eq 4 ]
      expand "k*(.${keys}oe:'REPLY=a':)"
      [ "$status" -ne 0 ]
      case $output in
        *"too many glob sort specifiers"*) ;;
        *) false ;;
      esac
      ;;
    *) other_shells ;;
  esac
}

@test "P adds words before or, after a caret, after each match" {
  case $(lab_shell_family) in
    zsh)
      expand 'full(/P:-d:)'
      expect_words -d full
      expand 'full(/^P:post:P:pre:)'
      expect_words full post pre
      expand 'full(/P:pre:^P:post:)'
      expect_words pre full post
      ;;
    *) other_shells ;;
  esac
}

@test "T and M mark the names and a plain file gets a blank, not nothing" {
  case $(lab_shell_family) in
    zsh)
      expand 'k0(T)'
      [ "$output" = 'k0 ' ]
      expand 'run.sh(T)'
      expect_words 'run.sh*'
      expand 'full(T)'
      expect_words full/
      expand 'dlink(T)'
      expect_words dlink@
      expand 'fifo(T)'
      expect_words 'fifo|'
      expand 'full(M)'
      expect_words full/
      expand 'k0(M)'
      expect_words k0
      ;;
    *) other_shells ;;
  esac
}

@test "N turns an unmatched pattern into zero words and without it zsh fails the command" {
  case $(lab_shell_family) in
    zsh)
      expand 'nope*(.N)'
      [ "$status" -eq 0 ]
      [ -z "$output" ]
      expand 'nope*(.)'
      [ "$status" -ne 0 ]
      case $output in
        *"no matches found: nope*(.)"*) ;;
        *) false ;;
      esac
      ;;
    *) other_shells ;;
  esac
}

@test "Y stops the scan after n matches and a number too large for an int is an error" {
  case $(lab_shell_family) in
    zsh)
      expand 'k*(.Y1)'
      [ "$status" -eq 0 ]
      n=$(count_words)
      [ "$n" -eq 1 ]
      expand 'k*(.Y2)'
      n=$(count_words)
      [ "$n" -eq 2 ]
      expand 'k*(Y99999999999999999999)'
      [ "$status" -ne 0 ]
      case $output in
        *"value too big"*) ;;
        *) false ;;
      esac
      ;;
    *) other_shells ;;
  esac
}

@test "a parenthesised name is parsed as a qualifier list and the qualifiers must end the pattern" {
  case $(lab_shell_family) in
    zsh)
      expand 'k0(1)'
      [ "$status" -ne 0 ]
      case $output in
        *"unknown file attribute: 1"*) ;;
        *) false ;;
      esac
      expand 'nested(/)/inner/*(.)'
      [ "$status" -ne 0 ]
      case $output in
        *"bad pattern"*) ;;
        *) false ;;
      esac
      expand 'k*(.oLoL)'
      [ "$status" -ne 0 ]
      case $output in
        *"doubled sort specifier"*) ;;
        *) false ;;
      esac
      # An alternation is not a qualifier list, and doubling the parentheses forces a pattern group.
      expand '(k0|k1)'
      expect_words k0 k1
      expand 'k((0))'
      expect_words k0
      ;;
    *) other_shells ;;
  esac
}

@test "colon modifiers rewrite the matched names after the qualifiers ran" {
  case $(lab_shell_family) in
    zsh)
      expand 'full(/:s/ll/LL/)'
      expect_words fuLL
      expand 'nested/inner/*(.:t)'
      expect_words deep.txt
      expand 'm*(.om[1]:u)'
      expect_words M3
      ;;
    *) other_shells ;;
  esac
}

@test "** does not follow symlinks and *** does" {
  case $(lab_shell_family) in
    zsh)
      expand '**/x(.)'
      expect_words full/x
      expand '***/x(.)'
      expect_words dlink/x full/x
      ;;
    *) other_shells ;;
  esac
}

@test "NO_BARE_GLOB_QUAL leaves only (#q...) and emulate sh or ksh drops the bare form" {
  case $(lab_shell_family) in
    zsh)
      run_lab_c 'cd "$1" || exit 9; eval "$2"' x "$FX" \
        'setopt nobareglobqual extendedglob; eval "set -- k*(.)"; echo "bare=$?"; eval "set -- k*(#q.)"; echo "hash=$#"'
      [ "$status" -eq 0 ]
      case $output in
        *"no matches found: k*(.)"*) ;;
        *) false ;;
      esac
      case $output in
        *"bare=1"*"hash=4"*) ;;
        *) false ;;
      esac
      run_lab_c 'cd "$1" || exit 9; eval "$2"' x "$FX" \
        "emulate sh -c 'eval \"set -- k*(.)\"'; echo \"sh=\$?\"; emulate ksh -c 'eval \"set -- k*(.)\"; echo \"ksh=\$*\"'"
      case $output in
        *"parse error"*"sh=1"*"ksh=k*(.)"*) ;;
        *) false ;;
      esac
      ;;
    *) other_shells ;;
  esac
}

@test "(#q) makes a qualifier work inside [[ ]] and qualifier groups can be chained" {
  case $(lab_shell_family) in
    zsh)
      run_lab_c 'cd "$1" || exit 9; eval "$2"' x "$FX" \
        'setopt extendedglob; [[ -n k*(#qN) ]] && echo yes; [[ -n nope*(#qN) ]] || echo none; [[ -n nope*(.) ]] && echo literal'
      [ "$status" -eq 0 ]
      want=$(printf '%s\n' yes none literal)
      [ "$output" = "$want" ]
      run_lab_c 'cd "$1" || exit 9; setopt extendedglob; eval "set -- k*(#q.)(#qOL[1])"; echo "$*"' x "$FX"
      [ "$output" = k1025 ]
      ;;
    *) other_shells ;;
  esac
}

@test "an unquoted parameter holding a qualifier list is only globbed under tilde or GLOB_SUBST and then e runs code" {
  case $(lab_shell_family) in
    zsh)
      pattern="k0(e:touch ./injected:)"
      run_lab_c 'cd "$1" || exit 9; x=$2; eval "set -- \$x"; echo "$*"' x "$FX" "$pattern"
      [ "$output" = "$pattern" ]
      [ ! -e "$FX/injected" ]
      run_lab_c 'cd "$1" || exit 9; x=$2; eval "set -- \$~x"; echo "$*"' x "$FX" "$pattern"
      [ "$output" = k0 ]
      [ -e "$FX/injected" ]
      ;;
    *) other_shells ;;
  esac
}

@test "a qualifier does not protect a leading-dash name from being read as an option" {
  : >"$FX/-rf"
  case $(lab_shell_family) in
    zsh)
      expand '-*(.)'
      expect_words -rf
      expand './-*(.)'
      expect_words ./-rf
      ;;
    *) other_shells ;;
  esac
}

@test "the demo prints each pattern with its words in angle brackets" {
  run_lab "$DEMO" "$FX"
  case $(lab_shell_family) in
    zsh)
      [ "$status" -eq 0 ]
      want=$(printf '%s\n' \
        'k*(.) -> <k0> <k1> <k1024> <k1025>' \
        'k*(.OL[1]) -> <k1025>' \
        'k*(.Lk1) -> <k1> <k1024>' \
        'm*(om[1]) -> <m3>' \
        'a*(n) -> <a2> <a9> <a10>' \
        '*(-@) -> <dangling>' \
        '*(@) -> <big> <dangling> <dlink> <lnk>' \
        "k*(.e:'(( \${#REPLY} > 2 ))':) -> <k1024> <k1025>" \
        'k0(T) -> <k0 >' \
        'nope*(.N) ->')
      [ "$output" = "$want" ]
      ;;
    zsh-sh | bash | dash | yash | busybox | posh)
      [ "$status" -ne 0 ]
      case $output in
        *"-> <"*) false ;;
        *) ;;
      esac
      ;;
    ksh93 | mksh)
      # The first eight patterns start with a ksh `*(pattern-list)`, match nothing, and stay
      # literal; `k0(T)` has no pattern operator before its parenthesis, so ksh93 and mksh
      # reject it as a syntax error and the demo stops there.
      [ "$status" -ne 0 ]
      [ "${#lines[@]}" -eq 9 ]
      [ "${lines[0]}" = 'k*(.) -> <k*(.)>' ]
      [ "${lines[7]}" = "k*(.e:'(( \${#REPLY} > 2 ))':) -> <k*(.e:(( \${#REPLY} > 2 )):)>" ]
      case ${lines[8]} in
        *"syntax error"*"\`(' unexpected" | *"syntax error: unexpected '('") ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}
