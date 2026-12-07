#!/usr/bin/env bats
# Tests for the zsh completion system lab.
# The scripts run under the shell under test (LAB_SHELL); the zsh code they exercise always runs
# in `zsh -f` children found on PATH, because completion is a zsh feature, so these tests prove
# the same thing whichever shell starts them. Only the capability probe differs per family.

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  export LABTMP="$BATS_TEST_TMPDIR"
  # Control-K (octal 013) is bound by session.zsh to a widget that records the line buffer.
  REC=$(printf '\013')
  TAB=$(printf '\t')
  # The dump header records the zsh version; a missing zsh fails every test here, never skips.
  ZV=$(zsh -fc 'print -rn -- $ZSH_VERSION') || return 1
  HDR=$TAB
}

# pty STYLE KEYS...: type KEYS into an interactive zsh with completion; result is in $output.
pty() {
  local style=$1
  shift
  export LABSTYLE=$style
  run_lab "$LAB/zrun.sh" pty "$@"
  [ "$status" -eq 0 ]
}

# line PATTERN: assert that exactly one output line equals PATTERN.
has_line() {
  printf '%s\n' "$output" | grep -qxF -- "$1"
}

count_lines() {
  printf '%s\n' "$output" | grep -c -- "$1" || true
}

# zsh_on_musl: succeed when the zsh on PATH is linked against musl (Alpine); ldd is absent on macOS.
zsh_on_musl() {
  local zsh libs
  zsh=$(command -v zsh) || return 1
  libs=$(ldd "$zsh" 2>/dev/null) || return 1
  case $libs in
    *musl*) return 0 ;;
    *) return 1 ;;
  esac
}

# comps_line: the comps= line of the last output.
comps_line() {
  printf '%s\n' "$output" | grep '^comps='
}

@test "probe: each shell family has the completion commands the specification of that shell gives it" {
  run_lab "$LAB/probe.sh"
  [ "$status" -eq 0 ]
  family=$(lab_shell_family)
  case $family in
    bash) [ "$output" = "$(printf 'compgen=yes\ncomplete=yes\ncompctl=no\nzstyle=no\ncompdef=no\ncompinit=no')" ] ;;
    zsh) [ "$output" = "$(printf 'compgen=no\ncomplete=no\ncompctl=yes\nzstyle=yes\ncompdef=no\ncompinit=no')" ] ;;
    # measured here on zsh 5.9.2: a zsh started in sh emulation has no zstyle or compctl until zmodload
    zsh-sh | dash | ksh93 | mksh | busybox | posh) [ "$output" = "$(printf 'compgen=no\ncomplete=no\ncompctl=no\nzstyle=no\ncompdef=no\ncompinit=no')" ] ;;
    yash)
      # yash has its own `complete` built-in and completion functions, so only the zsh and bash
      # specific names are asserted absent.
      has_line compgen=no
      has_line compctl=no
      has_line zstyle=no
      has_line compdef=no
      has_line compinit=no
      ;;
    *) false ;;
  esac
}

@test "TAB inserts the unambiguous prefix of two matches and the function reports two matches" {
  pty none "labcmd --mode=al${TAB}${REC}"
  has_line 'BUF[labcmd --mode=alp] CUR[17]'
  has_line 'RET 0 nmatches=2'
}

@test "TAB on a single match inserts it and a trailing space" {
  pty none "labcmd --mode=alph${TAB}${REC}"
  has_line 'BUF[labcmd --mode=alpha ] CUR[20]'
  has_line 'RET 0 nmatches=1'
}

@test "no match leaves the line unchanged and the function returns 1" {
  pty none "labcmd --mode=zz${TAB}${REC}"
  has_line 'BUF[labcmd --mode=zz] CUR[16]'
  has_line 'RET 1 nmatches=0'
}

@test "the function receives the command context, the words, CURRENT, and PREFIX" {
  pty none "labcmd --mode=al${TAB}${REC}"
  has_line 'CALL curcontext=:complete:labcmd: compstate_context=command CURRENT=2 words=labcmd,--mode=al PREFIX=--mode=al SUFFIX='
}

@test "_arguments with a -> state returns control with the argument context set" {
  pty none "labcmd ${TAB}${REC}"
  has_line 'STATE action curcontext=:complete:labcmd:argument-1'
  has_line 'BUF[labcmd st] CUR[9]'
  has_line 'RET 0 nmatches=3'
}

@test "the second TAB with AUTO_MENU starts menu completion and inserts the first match" {
  pty none "labcmd --mode=${TAB}${TAB}${REC}"
  has_line 'BUF[labcmd --mode=alpha] CUR[19]'
}

@test "completion functions run with the completion option set, xtrace off, and stdin from /dev/null" {
  pty none "setopt xtrace shwordsplit noextendedglob
print -r -- \"OUTERCMD xtrace=\${options[xtrace]} shwordsplit=\${options[shwordsplit]} extendedglob=\${options[extendedglob]}\" >>\"\$LABOUT\"
labcmd --mode=al${TAB}${REC}"
  has_line 'OUTERCMD xtrace=on shwordsplit=on extendedglob=off'
  has_line 'ENV xtrace=off shwordsplit=off extendedglob=on ifslen=5 stdin=eof'
}

@test "matcher-list runs the whole completion once per matcher until one matches" {
  pty ci "labcmd --mode=AL${TAB}${REC}"
  calls=$(count_lines '^CALL ')
  [ "$calls" -eq 2 ]
  if zsh_on_musl; then
    # Alpine 3.22 zsh 5.9 (musl), measured: when the candidates part at h and i (alpha, alpine) the
    # case-insensitive pass adds a stray I to the unambiguous prefix; alpha and alpxne give alp.
    has_line 'BUF[labcmd --mode=alpI] CUR[18]'
  else
    has_line 'BUF[labcmd --mode=alp] CUR[17]'
  fi
  pty none "labcmd --mode=AL${TAB}${REC}"
  calls=$(count_lines '^CALL ')
  [ "$calls" -eq 1 ]
  has_line 'BUF[labcmd --mode=AL] CUR[16]'
}

@test "tag-order tries the named tag first and stops when it has matches" {
  pty none "labalt a${TAB}${REC}"
  has_line 'BUF[labalt a] CUR[8]'
  pty tag-fruit "labalt a${TAB}${REC}"
  has_line 'BUF[labalt ap] CUR[9]'
}

@test "tag-order with a lone hyphen forbids the other tags, without it they are the fallback" {
  pty none "labalt app${TAB}${REC}"
  has_line 'BUF[labalt apple ] CUR[13]'
  pty tag-veg-first "labalt app${TAB}${REC}"
  has_line 'BUF[labalt apple ] CUR[13]'
  pty tag-veg-only "labalt app${TAB}${REC}"
  has_line 'BUF[labalt app] CUR[10]'
}

@test "compset -P moves the part up to the equals sign into IPREFIX" {
  pty none "labadd color=re${TAB}${REC}"
  has_line 'ADD0 PREFIX=color=re IPREFIX='
  has_line 'ADD1 PREFIX=re IPREFIX=color='
  has_line 'BUF[labadd color=red ] CUR[17]'
}

@test "compadd -S appends a suffix and no space" {
  pty none "labadd co${TAB}${REC}"
  has_line 'BUF[labadd color=] CUR[13]'
}

# shellcheck disable=SC2030 # false positive: bats `run` sets status in the test function itself
@test "bashcompinit gives a bash completion function COMP_WORDS and COMP_CWORD" {
  export LABBASH=1
  pty none "labbash tw${TAB}${REC}"
  has_line 'BASH COMP_CWORD=1 COMP_WORDS=labbash tw cur=tw'
  has_line 'BUF[labbash two ] CUR[12]'
}

# --- compinit, the dump file, and compaudit: no terminal needed ---

# fixture: DIR/fp holds _ta (#compdef ta) and _tb (#compdef tb).
fixture() {
  D="$BATS_TEST_TMPDIR/d"
  mkdir -p "$D/fp"
  printf '#compdef ta\n' >"$D/fp/_ta"
  printf '#compdef tb\n' >"$D/fp/_tb"
}

# dump_run [FLAG...]: run compinit with the flags; result in $output.
dump_run() {
  run_lab "$LAB/zrun.sh" dump "$D" run "$@"
  # shellcheck disable=SC2031 # false positive: this runs in the test shell, not a subshell
  [ "$status" -eq 0 ]
}

@test "compinit writes a dump whose header counts the underscore files and records the zsh version" {
  fixture
  dump_run
  has_line 'status=0'
  has_line 'dumpfile=present'
  has_line "header=#files: 2${HDR}version: ${ZV}"
  has_line 'comps=ta,tb'
}

@test "a changed #compdef line with an unchanged file count is not noticed until the dump is deleted" {
  fixture
  dump_run
  printf '#compdef ta2\n' >"$D/fp/_ta"
  dump_run
  has_line 'comps=ta,tb'
  rm "$D/dump"
  dump_run
  has_line 'comps=ta2,tb'
}

@test "a new function file changes the count, so compinit rescans and rewrites the dump" {
  fixture
  dump_run
  printf '#compdef tc\n' >"$D/fp/_tc"
  dump_run
  has_line "header=#files: 3${HDR}version: ${ZV}"
  has_line 'comps=ta,tb,tc'
}

@test "compinit -C trusts the dump and skips the rescan even when files were added" {
  fixture
  dump_run
  printf '#compdef tc\n' >"$D/fp/_tc"
  dump_run -C
  has_line 'comps=ta,tb'
  has_line "header=#files: 2${HDR}version: ${ZV}"
}

@test "compinit -D neither reads nor writes a dump" {
  fixture
  dump_run -D
  has_line 'dumpfile=absent'
  has_line 'comps=ta,tb'
}

@test "a dump from another zsh version is regenerated" {
  fixture
  dump_run
  # sed -i differs between GNU and BSD, so rewrite the first line with a temp file.
  {
    printf '#files: 2\tversion: 0.0\n'
    tail -n +2 "$D/dump"
  } >"$D/dump.new"
  mv "$D/dump.new" "$D/dump"
  printf '#compdef ta2\n' >"$D/fp/_ta"
  dump_run
  has_line 'comps=ta2,tb'
}

@test "compaudit lists a world-writable directory in fpath and compinit -i drops it from fpath" {
  fixture
  run_lab "$LAB/zrun.sh" dump "$D" audit
  [ "$status" -eq 0 ]
  has_line 'status=0'
  chmod o+w "$D/fp"
  run_lab "$LAB/zrun.sh" dump "$D" audit
  [ "$status" -eq 0 ]
  has_line 'status=1'
  has_line 'output=There are insecure directories:'
  has_line 'DIR/fp'
  dump_run -i
  has_line 'comps='
  has_line 'fpath=DIR/fp2'
  dump_run -u
  has_line 'comps=ta,tb'
  has_line 'fpath=DIR/fp,DIR/fp2'
  chmod o-w "$D/fp"
}

@test "compdef maps extra command names and services onto an existing function" {
  fixture
  run_lab "$LAB/zrun.sh" dump "$D" alias
  [ "$status" -eq 0 ]
  has_line 'tx=_ta ty=_ta ty_service=ta'
}

@test "compdef is missing before compinit, and an fpath entry added after compinit is not registered" {
  fixture
  mkdir -p "$D/fp3"
  printf '#compdef te\n' >"$D/fp3/_te"
  run_lab "$LAB/zrun.sh" dump "$D" early
  [ "$status" -eq 0 ]
  has_line 'status=127'
  has_line 'notfound=yes'
  run_lab "$LAB/zrun.sh" dump "$D" late
  [ "$status" -eq 0 ]
  has_line 'te_registered=0'
}

# --- zstyle lookup: no terminal needed ---

@test "zstyle picks the most specific pattern whatever the definition order" {
  run_lab "$LAB/zrun.sh" style order
  [ "$status" -eq 0 ]
  [ "$output" = 'ls=yes kill_processes=no kill_jobs=maybe' ]
}

@test "zstyle breaks a tie between equally specific patterns in favour of the one defined first" {
  run_lab "$LAB/zrun.sh" style tie
  [ "$status" -eq 0 ]
  [ "$output" = 'pick=first' ]
}

@test "zstyle -e re-evaluates its code on every lookup" {
  run_lab "$LAB/zrun.sh" style dynamic
  [ "$status" -eq 0 ]
  [ "$output" = 'lookups=1,2,3 n=3' ]
}

# --- cost of compinit on this machine's real fpath ---

@test "compinit with a dump registers the same commands as a full scan, and -C does too" {
  mkdir -p "$BATS_TEST_TMPDIR/t"
  run_lab "$LAB/zrun.sh" timing "$BATS_TEST_TMPDIR/t" -D
  [ "$status" -eq 0 ]
  scan_comps=$(comps_line)
  [ "$scan_comps" != 'comps=0' ]
  printf '%s\n' "$output" | grep -q '^header=-$'
  run_lab "$LAB/zrun.sh" timing "$BATS_TEST_TMPDIR/t"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -q '^header=#files: [1-9]'
  got=$(comps_line)
  [ "$got" = "$scan_comps" ]
  run_lab "$LAB/zrun.sh" timing "$BATS_TEST_TMPDIR/t" -C
  [ "$status" -eq 0 ]
  got=$(comps_line)
  [ "$got" = "$scan_comps" ]
}
