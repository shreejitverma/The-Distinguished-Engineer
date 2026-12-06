#!/usr/bin/env bats
# Tests for Zsh Line Editor widgets.
# Interactive scenarios start "zsh -i" on a pseudo-terminal (zle-drive.sh, through zsh/zpty) and type at it,
# because the line editor exists only on a terminal; they run the same under every LAB_SHELL because the
# editor under test is always zsh.
# Tests that depend on the shell under test (which commands exist, what zle does in a script) branch on
# lab_shell_family.

setup() {
  load ../lib/lab
  DRIVE="${BATS_TEST_DIRNAME}/zle-drive.sh"
  export ZLE_LAB_TMP="${BATS_TEST_TMPDIR}"
}

# drive SCENARIO: run one interactive scenario; its log is in $output.
drive() {
  run_lab "${DRIVE}" "$1"
  [ "${status}" -eq 0 ] || {
    echo "scenario $1 failed with status ${status}: ${output}" >&2
    return 1
  }
}

# has_line LINE: the exact LINE is one of the lines of $output.
has_line() {
  local line
  while IFS= read -r line; do
    [ "${line}" = "$1" ] && return 0
  done <<<"${output}"
  return 1
}

# line_matching GLOB: print the first line of $output that matches the shell pattern GLOB.
line_matching() {
  local line
  while IFS= read -r line; do
    # shellcheck disable=SC2254 # the pattern is the caller's glob, on purpose
    case ${line} in
      $1)
        printf '%s\n' "${line}"
        return 0
        ;;
      *) ;;
    esac
  done <<<"${output}"
  return 1
}

# not_found_status: the status `command -v` returns for a missing name in the shell under test.
# POSIX only requires a non-zero status; dash and BusyBox ash return 127, the others 1.
not_found_status() {
  case $(lab_shell_family) in
    dash | busybox) echo 127 ;;
    *) echo 1 ;;
  esac
}

# whole_part LINE: the digits before the decimal point of the number after the last '=' in LINE.
whole_part() {
  local number=${1##*=}
  printf '%s\n' "${number%%.*}"
}

@test "zle, bindkey and vared exist only in zsh itself, bind in bash and mksh, bindkey in yash" {
  run_lab "${BATS_TEST_DIRNAME}/presence.sh"
  [ "${status}" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "${output}" = $'zle=yes\nbindkey=yes\nvared=yes\nbind=no' ] ;;
    bash | mksh) [ "${output}" = $'zle=no\nbindkey=no\nvared=no\nbind=yes' ] ;;
    yash) [ "${output}" = $'zle=no\nbindkey=yes\nvared=no\nbind=no' ] ;;
    zsh-sh | dash | busybox | posh | ksh93) [ "${output}" = $'zle=no\nbindkey=no\nvared=no\nbind=no' ] ;;
    *) false ;;
  esac
}

@test "zsh started as 'zsh --emulate sh' does not autoload the zle builtins, but zmodload brings them in" {
  case $(lab_shell_family) in
    zsh-sh)
      run_lab_c 'zle -l; echo "status=$?"'
      [[ ${output} == *"command not found: zle"*"status=127" ]]
      run_lab_c 'zmodload zsh/zle && zle -N x && echo defined'
      [ "${status}" -eq 0 ]
      [ "${output}" = "defined" ]
      ;;
    zsh)
      run_lab_c 'zle -N x && echo defined'
      [ "${output}" = "defined" ]
      ;;
    bash | dash | busybox | posh | mksh | ksh93 | yash)
      want=$(not_found_status)
      run_lab_c 'command -v zle >/dev/null 2>&1; echo "found=$?"'
      [ "${output}" = "found=${want}" ]
      ;;
    *) false ;;
  esac
}

@test "zle outside the editor: status 1, widgets cannot be called, dot names are protected" {
  run_lab "${BATS_TEST_DIRNAME}/outside-zle.sh"
  [ "${status}" -eq 0 ]
  case $(lab_shell_family) in
    zsh)
      expected=$(printf '%s\n' \
        'define-status=0' \
        'bare-status=1' \
        'call-status=1' \
        'call-msg=needs-active-zle' \
        'dot-define-status=1' \
        'dot-define-msg=protected' \
        'dot-delete-status=1' \
        'list-user-status=0' \
        'list-user-vs-builtin-status=1' \
        'list-all-status=0' \
        'list-missing-status=1' \
        'builtin-widget-names-at-least-300=yes' \
        'keymaps=.safe command emacs isearch main vicmd viins viopp visual ' \
        'widget-user=user:handler widget-builtin=builtin widget-dot=builtin' \
        'unbound="^X1" undefined-key')
      [ "${output}" = "${expected}" ]
      ;;
    zsh-sh | bash | dash | busybox | posh | mksh | ksh93 | yash)
      [ "${output}" = "zle=absent" ]
      ;;
    *) false ;;
  esac
}

@test "main is linked to viins when EDITOR contains 'vi' (nvim does), else to emacs" {
  case $(lab_shell_family) in
    zsh)
      case $(lab_shell_version) in
        5.[0-9] | 5.[0-9].*) ;;
        *) false ;;
      esac
      EDITOR=nvim VISUAL='' run_lab_c 'bindkey -lL main'
      [ "${output}" = "bindkey -A viins main" ]
      EDITOR=ed VISUAL='' run_lab_c 'bindkey -lL main'
      [ "${output}" = "bindkey -A emacs main" ]
      EDITOR='' VISUAL=vim run_lab_c 'bindkey -lL main'
      [ "${output}" = "bindkey -A viins main" ]
      ;;
    zsh-sh | bash | dash | busybox | posh | mksh | ksh93 | yash)
      want=$(not_found_status)
      run_lab_c 'command -v zle >/dev/null 2>&1; echo "found=$?"'
      [ "${output}" = "found=${want}" ]
      ;;
    *) false ;;
  esac
}

@test "a widget sees BUFFER and CURSOR, and LBUFFER and RBUFFER split at the cursor" {
  drive buffer
  [ "${output%%$'\nraw'*}" = "END BUFFER='hello world' CURSOR=6 LBUFFER='hello ' RBUFFER='world' KEYMAP=main" ]
}

@test "assigning BUFFER from a widget keeps the cursor offset" {
  drive upcase
  has_line "END BUFFER='ABC' CURSOR=2 LBUFFER='AB' RBUFFER='C' KEYMAP=main"
}

@test "WIDGET is the running widget, LASTWIDGET the previous one, KEYS the typed keys" {
  drive info
  has_line "info WIDGET=lab-info LASTWIDGET=self-insert KEYS=^X2 WIDGETFUNC=lab-info WIDGETSTYLE=''"
}

@test "one undo reverts both edits a user widget made" {
  drive undo-merged
  has_line "END BUFFER='abc' CURSOR=3 LBUFFER='abc' RBUFFER='' KEYMAP=main"
}

@test "zle split-undo inside a widget makes undo revert only the second edit" {
  drive undo-split
  has_line "END BUFFER='abcX' CURSOR=3 LBUFFER='abc' RBUFFER='X' KEYMAP=main"
}

@test "zle -U input is read after the widget returns, the last string pushed first" {
  drive push
  has_line "push inside='' before=''"
  has_line "END BUFFER='aaabbb' CURSOR=6 LBUFFER='aaabbb' RBUFFER='' KEYMAP=main"
}

@test "read -k in a widget reads the next key from the terminal and the editor never sees it" {
  drive readkey
  has_line "readkey=Z"
  has_line "END BUFFER='' CURSOR=0 LBUFFER='' RBUFFER='' KEYMAP=main"
}

@test "the standard input of a widget function is /dev/null, not the terminal" {
  drive stdin
  has_line "stdin tty=no bytes=0"
}

@test "NUMERIC holds the numeric argument for one command and is unset afterwards" {
  drive numeric
  first=$(line_matching 'numeric=*')
  [ "${first}" = "numeric=5" ]
  has_line "numeric=unset"
}

@test "bindkey -s pushes its replacement string back as input" {
  drive macro
  has_line "END BUFFER='echo macro' CURSOR=10 LBUFFER='echo macro' RBUFFER='' KEYMAP=main"
}

@test "a bindkey -s macro that expands to itself stops after twenty replacements with an error" {
  drive macro-loop
  has_line "raw bold=0 loop-error=1 bell=0"
  has_line "END BUFFER='' CURSOR=0 LBUFFER='' RBUFFER='' KEYMAP=main"
}

@test "redefining self-insert changes what typing does" {
  drive override-self-insert
  has_line "END BUFFER='AB' CURSOR=2 LBUFFER='AB' RBUFFER='' KEYMAP=main"
}

@test "zle .self-insert still reaches the builtin while self-insert is redefined" {
  drive dot-self-insert
  has_line "END BUFFER='i' CURSOR=1 LBUFFER='i' RBUFFER='' KEYMAP=main"
}

@test "region_highlight makes the next redraw emit bold, and a plain line does not" {
  drive highlight
  has_line "region_highlight='0 3 bold memo=lab'"
  has_line "raw bold=1 loop-error=0 bell=0"
  drive plain
  has_line "raw bold=0 loop-error=0 bell=0"
}

@test "a prefix binding waits KEYTIMEOUT for more keys before it runs" {
  drive keytimeout-long
  elapsed=$(line_matching 'elapsed_ms=*')
  ms=$(whole_part "${elapsed}")
  [ "${ms}" -ge 900 ]
  line_matching 'short at=*' >/dev/null
  if line_matching 'long at=*' >/dev/null; then false; fi
}

@test "typing the longer sequence at once runs the long binding and never the prefix one" {
  drive keytimeout-fast
  elapsed=$(line_matching 'elapsed_ms=*')
  ms=$(whole_part "${elapsed}")
  [ "${ms}" -lt 900 ]
  line_matching 'long at=*' >/dev/null
  if line_matching 'short at=*' >/dev/null; then false; fi
}

@test "zle-line-init runs once per line, zle-keymap-select gets the old keymap as \$1 and does not run at init" {
  drive hooks
  [ "${lines[0]}" = "init KEYMAP=main" ]
  [ "${lines[1]}" = "keymap-select new=vicmd old=main" ]
  [ "${lines[2]}" = "keymap-select new=main old=vicmd" ]
  has_line "redraws-positive=1"
  has_line "END BUFFER='x' CURSOR=1 LBUFFER='x' RBUFFER='' KEYMAP=main"
}

@test "zle-line-finish sees the accepted line, and zle-line-init runs again for the next prompt" {
  drive finish
  [ "${lines[0]}" = "init KEYMAP=main" ]
  [ "${lines[1]}" = "finish BUFFER='echo hi'" ]
  [ "${lines[2]}" = "init KEYMAP=main" ]
  [ "${lines[3]}" = "END BUFFER='' CURSOR=0 LBUFFER='' RBUFFER='' KEYMAP=main" ]
}

@test "zle -F calls a plain function with the ready fd, and a -w widget can edit BUFFER" {
  drive fd-handler
  has_line "fd-plain fd-is-arg=1 line=ping"
  has_line "fd-widget line=from-fifo"
  has_line "END BUFFER='from-fifo' CURSOR=0 LBUFFER='' RBUFFER='from-fifo' KEYMAP=main"
}

@test "a trap can call zle -I while the editor waits for a key" {
  drive trap
  has_line "trap zle-I status=0"
}

@test "a binding that ends in ^D on an empty line is EOF: the widget never runs and the shell exits" {
  drive eof-empty
  has_line "inner-shell-exited=yes"
}

@test "the same ^D binding on a non-empty line runs its widget" {
  drive eof-nonempty
  has_line "END eofdump BUFFER='x'"
}

@test "a widget that returns non-zero makes the editor beep, and calling it with zle does not" {
  drive beep
  has_line "raw bold=0 loop-error=0 bell=1"
  drive beep-via-zle
  has_line "inner-status=1"
  has_line "raw bold=0 loop-error=0 bell=0"
}

@test "after zle-line-init has run, LASTWIDGET names the hook, not a key's widget" {
  drive info-first
  has_line "info WIDGET=lab-info LASTWIDGET=zle-line-init KEYS=^X2 WIDGETFUNC=lab-info WIDGETSTYLE=''"
}
