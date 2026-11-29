#!/usr/bin/env zsh
# Widgets used by the zle-session.zsh scenarios.
# The interactive zsh that the driver starts sources this file from its .zshrc.
# Every widget records what it saw in $ZLE_LAB_LOG, because a widget cannot print to the terminal
# without disturbing the display and the driver cannot parse the display reliably.

zmodload zsh/datetime

lab-log() {
  print -r -- "$*" >>"$ZLE_LAB_LOG"
}

# lab-bind KEYS WIDGET: bind in the emacs, viins and vicmd keymaps, so the same keys work in any mode.
lab-bind() {
  local km
  for km in emacs viins vicmd; do
    bindkey -M "$km" "$1" "$2"
  done
}

# END line: the driver stops waiting when it sees one.
lab-dump() {
  lab-log "END BUFFER=${(qq)BUFFER} CURSOR=$CURSOR LBUFFER=${(qq)LBUFFER} RBUFFER=${(qq)RBUFFER} KEYMAP=$KEYMAP"
}
zle -N lab-dump
lab-bind '^XD' lab-dump

# Bound to a sequence whose last key is the tty EOF character (^D): on an empty line ZLE treats
# the key as end-of-file before it looks at the binding.
lab-eofdump() {
  lab-log "END eofdump BUFFER=${(qq)BUFFER}"
}
zle -N lab-eofdump
lab-bind '^X^D' lab-eofdump

# Rewrites BUFFER in place; CURSOR must keep its offset (BUFFER assignment semantics).
lab-upcase() {
  BUFFER=${(U)BUFFER}
}
zle -N lab-upcase
lab-bind '^X1' lab-upcase

# WIDGET, LASTWIDGET and KEYS as the widget sees them; (V) makes control characters visible.
lab-info() {
  lab-log "info WIDGET=$WIDGET LASTWIDGET=$LASTWIDGET KEYS=${(V)KEYS} WIDGETFUNC=$WIDGETFUNC WIDGETSTYLE=${(qq)WIDGETSTYLE}"
}
zle -N lab-info
lab-bind '^X2' lab-info

# Two separate assignments to BUFFER inside one widget invocation.
lab-two-edits() {
  BUFFER+=X
  BUFFER+=Y
}
zle -N lab-two-edits
lab-bind '^X3' lab-two-edits

# The same two edits with an undo boundary between them.
lab-split-edits() {
  BUFFER+=X
  zle split-undo
  BUFFER+=Y
}
zle -N lab-split-edits
lab-bind '^X4' lab-split-edits

# zle -U pushes input; BUFFER is unchanged until the widget returns.
lab-push() {
  local before=$BUFFER
  zle -U bbb
  zle -U aaa
  lab-log "push inside=${(qq)BUFFER} before=${(qq)before}"
}
zle -N lab-push
lab-bind '^X5' lab-push

# read -k reads a key from the terminal even though the widget's stdin is /dev/null.
lab-readkey() {
  local ch
  read -k 1 ch
  lab-log "readkey=$ch"
}
zle -N lab-readkey
lab-bind '^X6' lab-readkey

# Standard input of a widget function: /dev/null, not the terminal.
lab-stdin() {
  local n
  n=$(($(/bin/cat | /usr/bin/wc -c)))
  if [[ -t 0 ]]; then
    lab-log "stdin tty=yes bytes=$n"
  else
    lab-log "stdin tty=no bytes=$n"
  fi
}
zle -N lab-stdin
lab-bind '^X7' lab-stdin

# NUMERIC is unset unless the user gave a numeric argument.
lab-numeric() {
  lab-log "numeric=${NUMERIC-unset}"
}
zle -N lab-numeric
lab-bind '^X8' lab-numeric

# Keys that are a bound prefix of a longer bound sequence: ZLE waits KEYTIMEOUT before firing the short one.
lab-short() {
  lab-log "short at=$EPOCHREALTIME"
}
lab-long() {
  lab-log "long at=$EPOCHREALTIME"
}
zle -N lab-short
zle -N lab-long
lab-bind '^Xp' lab-short
lab-bind '^Xpq' lab-long

# A self-insert replacement, as in the zshzle manual's caps-lock example.
lab-self-insert-upper() {
  LBUFFER+=${(U)KEYS[-1]}
}
zle -N lab-self-insert-upper

# Calls the immortal name: still the builtin even while self-insert is redefined.
lab-dot-insert() {
  zle .self-insert
}
zle -N lab-dot-insert

# Region highlighting: set a highlight on the first three characters.
lab-highlight() {
  region_highlight=("0 3 bold memo=lab")
  lab-log "region_highlight=${(qq)region_highlight[1]}"
}
zle -N lab-highlight
lab-bind '^X9' lab-highlight

# Trap output must call zle -I first; the trap logs the status of that call.
TRAPUSR1() {
  zle -I
  lab-log "trap zle-I status=$?"
}

# lab-hooks-on: install the four special widgets that the manual lists as hooks.
lab-hook-init() {
  lab-log "init KEYMAP=$KEYMAP"
}
lab-hook-keymap() {
  lab-log "keymap-select new=$KEYMAP old=$1"
}
lab-hook-finish() {
  lab-log "finish BUFFER=${(qq)BUFFER}"
}
lab-hook-redraw() {
  ((lab_redraws++))
}
lab-hooks-on() {
  typeset -gi lab_redraws=0
  zle -N zle-line-init lab-hook-init
  zle -N zle-keymap-select lab-hook-keymap
  zle -N zle-line-finish lab-hook-finish
  zle -N zle-line-pre-redraw lab-hook-redraw
}
lab-redraw-dump() {
  lab-log "redraws-positive=$((lab_redraws > 0))"
}
zle -N lab-redraw-dump
lab-bind '^XR' lab-redraw-dump

# A widget that fails: a non-zero status makes the editor beep when BEEP is set.
lab-fail() {
  return 1
}
zle -N lab-fail
lab-bind '^XB' lab-fail

# The same failure reached through the zle builtin: no beep, the caller gets the status.
lab-fail-via-zle() {
  zle lab-fail
  lab-log "inner-status=$?"
}
zle -N lab-fail-via-zle
lab-bind '^Xb' lab-fail-via-zle
