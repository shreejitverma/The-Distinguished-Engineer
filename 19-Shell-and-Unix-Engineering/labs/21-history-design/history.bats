#!/usr/bin/env bats
# History design: what an interactive shell really writes to its history file, and when.
# The sessions run an interactive shell on a pseudo-terminal (ptydrive.c), so the shell under
# test (LAB_SHELL) decides everything: format, filtering, truncation, append versus rewrite.

setup_file() {
  "${CC:-cc}" -std=c99 -Wall -Wextra -Werror -o "$BATS_FILE_TMPDIR/ptydrive" "$BATS_TEST_DIRNAME/ptydrive.c"
}

setup() {
  load ../lib/lab
  CAPS="$BATS_TEST_DIRNAME/caps.sh"
  PTY="$BATS_FILE_TMPDIR/ptydrive"
  HOME_DIR="$BATS_TEST_TMPDIR/home"
  HF="$BATS_TEST_TMPDIR/hist"
  mkdir -p "$HOME_DIR"
  : >"$HOME_DIR/.zshrc" # stops zsh from offering its new-user wizard
  family=$(lab_shell_family)
  if [ "$family" = busybox ]; then
    busybox_persists=$(probe_busybox_persistence)
  fi
}

# session LINES [VAR=VALUE...]: type LINES (newline separated) into an interactive shell of the
# family under test, started with HISTFILE=$HF, an empty HOME, and the extra variables.
# The transcript lands in $output and the shell's exit status in $status.
session() {
  local lines=$1 flags
  shift
  printf '%s\n' "$lines" >"$BATS_TEST_TMPDIR/script"
  lab_shell_words
  case $family in
    bash) flags=(--norc --noprofile -i) ;;
    zsh) flags=(-d -i) ;; # -d skips /etc/zshrc but keeps RCS, which the exit-time save needs
    zsh-sh) flags=(-i) ;; # emulating sh already skips /etc/zshrc, and sh mode has no -d
    dash | busybox | posh | mksh | ksh93 | yash) flags=(-i) ;;
    *) false ;;
  esac
  run env -i PATH="$PATH" HOME="$HOME_DIR" TERM=dumb HISTFILE="$HF" SAVEHIST=1000 "$@" \
    "$PTY" 500 60 "$BATS_TEST_TMPDIR/script" "${LAB_SHELL_WORDS[@]}" "${flags[@]}"
  [ "$status" -eq 0 ]
}

# probe_busybox_persistence: print yes when the BusyBox binary under test was built with
# FEATURE_EDITING_SAVEHISTORY, no otherwise. ash reads the HISTFILE variable, and defaults it to
# $HOME/.ash_history, only inside that option's #if (busybox-1.37.0 shell/ash.c), so the name
# is present in the binary exactly when the build can save history (Alpine yes, Debian no).
# This reads the build, not a session, so the tests below still check the behavior itself.
probe_busybox_persistence() {
  local bin
  lab_shell_words
  bin=$(command -v "${LAB_SHELL_WORDS[0]}") || return 2
  if LC_ALL=C grep -q -a -F HISTFILE "$bin"; then
    printf '%s\n' yes
  else
    printf '%s\n' no
  fi
}

# count PATTERN: set n to the number of entries of the history file matching the extended regex.
# NUL bytes become newlines first, because mksh separates its binary records with NUL only.
count() {
  local records rc=0
  records=$(LC_ALL=C tr '\000' '\n' <"$HF") || return 1
  n=$(LC_ALL=C grep -a -c -E -- "$1" <<<"$records") || rc=$?
  [ "$rc" -le 1 ]
}

# prefill LINES...: write a plain-text history file with mode 0600, because yash refuses a file
# with any group or other permission bit and then runs without history (history.c, open_histfile).
prefill() {
  printf '%s\n' "$@" >"$HF"
  chmod 600 "$HF"
}

# first2: set magic to the first two bytes of the history file in hex, the magic number of binary formats.
first2() {
  local hex
  hex=$(od -An -tx1 -N2 "$HF")
  magic=${hex// /}
}

# keeps_history: true when this shell has a history file at all (BusyBox ash builds may not).
keeps_history() {
  case $family in
    dash | posh) return 1 ;;
    busybox) [ "$busybox_persists" = yes ] ;;
    bash | zsh | zsh-sh | ksh93 | mksh | yash) return 0 ;;
    *) false ;;
  esac
}

@test "a non-interactive shell has no history file and a family specific default size" {
  run_lab "$CAPS"
  [ "$status" -eq 0 ]
  case $family in
    bash) [ "$output" = "fc=yes history=yes HISTSIZE=unset HISTFILE=unset SAVEHIST=unset HISTFILESIZE=unset" ] ;;
    zsh | zsh-sh) [ "$output" = "fc=yes history=yes HISTSIZE=30 HISTFILE=unset SAVEHIST=0 HISTFILESIZE=unset" ] ;;
    ksh93) # the predefined history='hist -l' alias exists non-interactively in 93u+ 2012, not in 93u+m
      case $(lab_shell_version) in
        *93u+m*) [ "$output" = "fc=yes history=no HISTSIZE=unset HISTFILE=unset SAVEHIST=unset HISTFILESIZE=unset" ] ;;
        *) [ "$output" = "fc=yes history=yes HISTSIZE=unset HISTFILE=unset SAVEHIST=unset HISTFILESIZE=unset" ] ;;
      esac
      ;;
    mksh | yash) case $output in "fc=yes history=yes "*" HISTFILE=unset "*) ;; *) false ;; esac ;;
    dash | posh) case $output in *" history=no HISTSIZE=unset HISTFILE=unset SAVEHIST=unset HISTFILESIZE=unset") ;; *) false ;; esac ;;
    busybox) case $output in "fc=no history="*" HISTFILE=unset "*) ;; *) false ;; esac ;;
    *) false ;;
  esac
}

@test "an interactive session writes its history file at exit, in the shell's own format" {
  session $'echo one\n echo hidden\necho two\nexit'
  if ! keeps_history; then
    [ ! -e "$HF" ]
    return 0
  fi
  case $family in
    bash | zsh | zsh-sh)
      got=$(<"$HF")
      [ "$got" = $'echo one\n echo hidden\necho two\nexit' ]
      ;;
    ksh93) # HIST_UNDO 0201 then the version byte, then NUL terminated commands (history.c)
      first2
      [ "$magic" = 8101 ]
      count 'echo (one|two)'
      [ "$n" -eq 2 ]
      ;;
    mksh) # HMAGIC1 0xAB, HMAGIC2 0xCD (histrap.c)
      first2
      [ "$magic" = abcd ]
      count 'echo (one|two)'
      [ "$n" -eq 2 ]
      ;;
    yash)
      case $(head -n 1 "$HF") in "#\$# yash history v0 r"*) ;; *) false ;; esac
      count '^[0-9A-F]+:[0-9A-F]+ echo (one|two)$'
      [ "$n" -eq 2 ]
      ;;
    busybox)
      count '^echo (one|two)$'
      [ "$n" -eq 2 ]
      ;;
    *) false ;;
  esac
}

@test "HISTCONTROL is a bash feature: ignoreboth drops the leading space line and the repeat" {
  session $'echo one\n echo hidden\necho two\necho two\nexit' HISTCONTROL=ignoreboth
  if ! keeps_history; then
    [ ! -e "$HF" ]
    return 0
  fi
  case $family in
    bash)
      got=$(<"$HF")
      [ "$got" = $'echo one\necho two\nexit' ]
      ;;
    zsh | zsh-sh | ksh93) # no filter at all: both lines are saved
      count 'echo hidden'
      [ "$n" -eq 1 ]
      count 'echo two'
      [ "$n" -eq 2 ]
      ;;
    mksh) # no HISTCONTROL, but a blank-led line and a repeat are never saved (lex.c getsc_line, histsave)
      count 'echo hidden'
      [ "$n" -eq 0 ]
      count 'echo two'
      [ "$n" -eq 1 ]
      ;;
    yash) # the bundled initialization script runs set --hist-space; repeats are kept
      count 'echo hidden'
      [ "$n" -eq 0 ]
      count 'echo two'
      [ "$n" -eq 2 ]
      ;;
    busybox) # a repeat of the previous line is skipped, a space-led line is kept (remember_in_history)
      count 'echo hidden'
      [ "$n" -eq 1 ]
      count 'echo two'
      [ "$n" -eq 1 ]
      ;;
    *) false ;;
  esac
}

@test "erasedups removes the older copy anywhere in the list, and only bash does it" {
  session $'echo a\necho b\necho a\nexit' HISTCONTROL=erasedups
  if ! keeps_history; then
    [ ! -e "$HF" ]
    return 0
  fi
  case $family in
    bash)
      got=$(<"$HF")
      [ "$got" = $'echo b\necho a\nexit' ]
      ;;
    zsh | zsh-sh | ksh93 | mksh | yash | busybox)
      count 'echo a'
      [ "$n" -eq 2 ]
      ;;
    *) false ;;
  esac
}

@test "timestamps in the history file are opt in and use a different syntax in bash and zsh" {
  case $family in
    zsh | zsh-sh) session $'setopt extendedhistory\necho one\necho two\nexit' ;;
    bash) session $'echo one\necho two\nexit' "HISTTIMEFORMAT=%F %T " ;;
    dash | busybox | posh | mksh | ksh93 | yash) session $'echo one\necho two\nexit' ;;
    *) false ;;
  esac
  if ! keeps_history; then
    [ ! -e "$HF" ]
    return 0
  fi
  case $family in
    bash) # one "#EPOCH" comment line before each entry, written because HISTTIMEFORMAT is set
      count '^#[0-9]{9,}$'
      # bash 4.3 fixed "history timestamps not saved if the history comment character is unset"
      # (CHANGES, bash-4.3-alpha section); macOS bash 3.2.57 writes none.
      case $(lab_shell_version) in
        3.* | 4.[0-2]*) [ "$n" -eq 0 ] ;;
        *) [ "$n" -eq 3 ] ;;
      esac
      count '^(echo one|echo two|exit)$'
      [ "$n" -eq 3 ]
      ;;
    zsh | zsh-sh) # ": START:ELAPSED;COMMAND" on every entry, including the setopt line
      count '^: [0-9]{9,}:[0-9]+;'
      [ "$n" -eq 4 ]
      count '^: [0-9]{9,}:[0-9]+;echo (one|two)$'
      [ "$n" -eq 2 ]
      ;;
    yash) # always timestamped: "NUMBER:TIME COMMAND" in hexadecimal
      count '^[0-9A-F]+:[0-9A-F]+ echo (one|two)$'
      [ "$n" -eq 2 ]
      ;;
    ksh93 | mksh | busybox)
      count '^(#[0-9]+|: [0-9]+:[0-9]+;)'
      [ "$n" -eq 0 ]
      ;;
    *) false ;;
  esac
}

@test "past HISTSIZE, bash rewrites the file unless histappend is set, and both lose commands" {
  case $family in
    bash) first_line='shopt -s histappend' ;;
    zsh | zsh-sh) first_line='unsetopt appendhistory' ;;
    dash | busybox | posh | mksh | ksh93 | yash) first_line='' ;;
    *) false ;;
  esac
  prefill old1 old2 old3
  session $'echo c1\necho c2\necho c3\necho c4\nexit' HISTSIZE=3 HISTFILESIZE=1000
  case $family in
    bash | zsh | zsh-sh) ;;
    dash | busybox | posh | mksh | ksh93 | yash)
      if keeps_history; then
        count 'echo c4'
        [ "$n" -eq 1 ]
      else
        got=$(<"$HF")
        [ "$got" = $'old1\nold2\nold3' ]
      fi
      return 0
      ;;
    *) false ;;
  esac
  # Without the append option the whole file is replaced by the in-memory list of 3 entries.
  got=$(<"$HF")
  if [ "$family" = bash ]; then
    [ "$got" = $'echo c3\necho c4\nexit' ]
  else
    # zsh appends by default (APPEND_HISTORY), so the old lines survive.
    [ "$got" = $'old1\nold2\nold3\necho c3\necho c4\nexit' ]
  fi
  prefill old1 old2 old3
  session "$first_line"$'\necho c1\necho c2\necho c3\necho c4\nexit' HISTSIZE=3 HISTFILESIZE=1000
  got=$(<"$HF")
  if [ "$family" = bash ]; then
    # With histappend the old lines survive, but c1 and c2 never reach the file.
    [ "$got" = $'old1\nold2\nold3\necho c3\necho c4\nexit' ]
  else
    # Without APPEND_HISTORY zsh rewrites the file from its list of 3 entries.
    [ "$got" = $'echo c3\necho c4\nexit' ]
  fi
}

@test "ksh93 and mksh delete a history file in another format, the others keep or import it" {
  prefill old1 old2 old3
  session $'echo new\nexit'
  if ! keeps_history; then
    count 'old1'
    [ "$n" -eq 1 ]
    count 'echo new'
    [ "$n" -eq 0 ]
    return 0
  fi
  case $family in
    bash | zsh | zsh-sh | busybox | yash)
      count 'old1'
      [ "$n" -eq 1 ]
      count 'echo new'
      [ "$n" -eq 1 ]
      ;;
    ksh93)
      count 'old1'
      [ "$n" -eq 0 ]
      first2
      [ "$magic" = 8101 ]
      count 'echo new'
      [ "$n" -eq 1 ]
      ;;
    mksh)
      count 'old1'
      [ "$n" -eq 0 ]
      first2
      [ "$magic" = abcd ]
      count 'echo new'
      [ "$n" -eq 1 ]
      ;;
    *) false ;;
  esac
}

@test "fc -s re-executes the previous command from the history list, where fc exists" {
  session $'echo ONE\nfc -s\nexit 0' # exit 0: where fc is missing, a bare exit would return 127
  repeats=$(printf '%s\n' "$output" | tr -d '\r' | grep -a -c -x ONE || true)
  run_lab_c 'command -v fc >/dev/null 2>&1'
  if [ "$status" -eq 0 ]; then
    [ "$repeats" -eq 2 ]
  else
    [ "$repeats" -eq 1 ]
  fi
}

@test "fc is an intrinsic utility: an external fc cannot see the history of the shell" {
  run_lab_c 'env fc -l 2>&1; echo "status=$?"'
  # Either there is no fc executable at all, or the one that exists runs in a fresh shell with an
  # empty history list; in no case does it list commands typed in the shell above it.
  listed=$(printf '%s\n' "$output" | grep -c -E '^[0-9]+' || true)
  case $output in
    *"status=0") [ "$listed" -eq 0 ] ;;
    *"status="[1-9]*) ;;
    *) false ;;
  esac
}
