#!/usr/bin/env zsh
# zle-session.zsh SCENARIO: run one ZLE scenario in an interactive zsh on a pseudo-terminal.
#
# The driver starts "zsh -i" under zpty with a private ZDOTDIR, waits for the first prompt,
# types the scenario's keys at it, and waits for a line starting with END in the log that the
# widgets write.
# It prints that log, one line per record, and (for the timing scenarios) elapsed_ms=N.
# Raw terminal output is kept in $ZLE_LAB_DIR/out.raw so a scenario can assert on escape sequences.
#
# Environment: ZLE_LAB_ZSH names the zsh to run inside the pty (default: zsh);
# ZLE_LAB_TMP must name an existing directory; the driver makes its own subdirectory in it.
# Exit status: 0 when the scenario ended, 3 when it timed out, 2 for a usage error.

emulate -L zsh
setopt err_return no_unset pipe_fail
zmodload zsh/zpty zsh/zselect zsh/datetime

(($# == 1)) || {
  print -u2 "usage: zle-session.zsh SCENARIO"
  exit 2
}
scenario=$1
here=${0:A:h}
zsh_bin=${ZLE_LAB_ZSH:-zsh}
[[ -n ${ZLE_LAB_TMP-} && -d $ZLE_LAB_TMP ]] || {
  print -u2 "ZLE_LAB_TMP must name a directory"
  exit 2
}
dir=$(mktemp -d "$ZLE_LAB_TMP/session.XXXXXX")
log=$dir/log
: >$log
: >$dir/out.raw
mkdir -p $dir/zd

# Scenario table: rc (extra .zshrc lines), steps (strings typed one at a time), keytimeout, wait (pattern).
rc=''
steps=()
keytimeout=40
mode=emacs
post=''
case $scenario in
  buffer)
    # type, move left five times with ^B, dump
    steps=('hello world' $'\x02\x02\x02\x02\x02' $'\x18D')
    ;;
  upcase)
    steps=(abc $'\x02' $'\x18'1 $'\x18D')
    ;;
  info)
    steps=(a $'\x182' $'\x18D')
    ;;
  undo-merged)
    steps=(abc $'\x183' $'\x1f' $'\x18D')
    ;;
  undo-split)
    steps=(abc $'\x184' $'\x1f' $'\x18D')
    ;;
  push)
    steps=($'\x185' $'\x18D')
    ;;
  readkey)
    steps=($'\x186' Z $'\x18D')
    ;;
  stdin)
    steps=($'\x187' $'\x18D')
    ;;
  numeric)
    steps=($'\x1b'5 $'\x188' $'\x188' $'\x18D')
    ;;
  macro)
    rc=$'bindkey -s \'^X0\' \'echo macro\'\n'
    steps=($'\x180' $'\x18D')
    ;;
  macro-loop)
    rc=$'bindkey -s \'^Xl\' \'^Xl\'\n'
    steps=($'\x18l')
    post=macro-loop
    ;;
  override-self-insert)
    rc=$'zle -N self-insert lab-self-insert-upper\n'
    steps=(ab $'\x18D')
    ;;
  dot-self-insert)
    rc=$'zle -N self-insert lab-self-insert-upper\nzle -N lab-dot-insert\nlab-bind \'^Xi\' lab-dot-insert\n'
    steps=($'\x18i' $'\x18D')
    ;;
  highlight)
    steps=(abcdef $'\x189' $'\x18D')
    ;;
  eof-empty)
    steps=($'\x18\x04')
    post=eof
    ;;
  eof-nonempty)
    steps=(x $'\x18\x04')
    ;;
  plain)
    steps=(abcdef $'\x18D')
    ;;
  beep)
    rc=$'setopt beep\n'
    steps=($'\x18B' $'\x18D')
    ;;
  beep-via-zle)
    rc=$'setopt beep\n'
    steps=($'\x18b' $'\x18D')
    ;;
  info-first)
    rc=$'lab-hooks-on\n'
    steps=($'\x182' $'\x18D')
    ;;
  keytimeout-long)
    keytimeout=100
    steps=($'\x18p')
    post=latency
    ;;
  keytimeout-fast)
    keytimeout=100
    steps=($'\x18pq')
    post=latency
    ;;
  hooks)
    mode=vi
    keytimeout=10
    rc=$'lab-hooks-on\n'
    # ESC (vi-cmd-mode), i (vi-insert), a typed character, then ask for the redraw count and dump
    steps=($'\x1b' i x $'\x18R' $'\x18D')
    ;;
  finish)
    rc=$'lab-hooks-on\n'
    steps=('echo hi' $'\r' $'\x18D')
    ;;
  fd-handler)
    rc=$'mkfifo $ZLE_LAB_DIR/fifo1 $ZLE_LAB_DIR/fifo2\nexec {lab_fd1}<>$ZLE_LAB_DIR/fifo1 {lab_fd2}<>$ZLE_LAB_DIR/fifo2\nlab-fd-plain() { local line; read -r line <&$1; lab-log "fd-plain fd-is-arg=$(( $1 == lab_fd1 )) line=$line" }\nlab-fd-widget() { local line; read -r line <&$1; BUFFER=$line; lab-log "fd-widget line=$line" }\nzle -N lab-fd-widget\nzle -F $lab_fd1 lab-fd-plain\nzle -F -w $lab_fd2 lab-fd-widget\n'
    steps=()
    post=fifo
    ;;
  trap)
    steps=()
    post=signal
    ;;
  *)
    print -u2 "unknown scenario: $scenario"
    exit 2
    ;;
esac

{
  print -r -- "export ZLE_LAB_LOG=${(q)log} ZLE_LAB_DIR=${(q)dir}"
  print -r -- "source ${(q)here}/widgets.zsh"
  print -r -- "KEYTIMEOUT=$keytimeout"
  print -r -- "PS1='> '"
  print -r -- "unsetopt prompt_sp prompt_cr beep"
  [[ $mode == vi ]] && print -r -- "bindkey -v" || print -r -- "bindkey -e"
  print -r -- "lab-log pid=\$\$"
  print -rn -- "$rc"
} >$dir/zd/.zshrc

# wait_log PATTERN SECONDS: poll the log (and drain the pty) until a line matches.
wait_log() {
  local end=$((EPOCHREALTIME + $2)) junk
  while ((EPOCHREALTIME < end)); do
    drain
    [[ $(<$log) == *$~1* ]] && return 0
    zselect -t 5 || true
  done
  return 1
}

# drain: move whatever the pty has produced into out.raw (the pty must not fill up).
drain() {
  local chunk
  while zpty -r -t lab chunk; do
    print -rn -- "$chunk" >>$dir/out.raw
  done
  return 0
}

zpty lab "exec env -i HOME=${(q)dir} PATH=${(q)PATH} TERM=xterm ZDOTDIR=${(q)dir}/zd LANG=C ${(q)zsh_bin} -d -i"
trap 'zpty -d lab 2>/dev/null' EXIT

wait_log '*pid=*' 20 || {
  print -u2 "no prompt"
  cat $log
  exit 3
}
# The first prompt exists once the editor has started; give the init hook (if any) time to log.
zselect -t 30 || true
drain
rc_status=0
typeset -F t0
for s in $steps; do
  t0=$EPOCHREALTIME
  zpty -w -n lab "$s"
  zselect -t 10 || true
  drain
done

case $post in
  fifo)
    wait_log '*pid=*' 5
    print -r -- 'ping' >$dir/fifo1
    wait_log '*fd-plain*' 10 || rc_status=3
    print -r -- 'from-fifo' >$dir/fifo2
    wait_log '*fd-widget*' 10 || rc_status=3
    zpty -w -n lab $'\x18D'
    ;;
  signal)
    for line in ${(f)"$(<$log)"}; do
      [[ $line == pid=* ]] && pid=${line#pid=}
    done
    kill -USR1 $pid
    wait_log '*trap zle-I*' 10 || rc_status=3
    zpty -w -n lab $'\x18D'
    ;;
  eof)
    for _ in {1..100}; do
      zpty -t lab || break
      drain
      zselect -t 10 || true
    done
    if zpty -t lab; then print -r -- "inner-shell-exited=no"; else print -r -- "inner-shell-exited=yes"; fi
    ;;
  latency)
    wait_log '*(short|long) at=*' 20 || rc_status=3
    ;;
  macro-loop)
    zselect -t 100 || true
    drain
    zpty -w -n lab $'\x18D'
    ;;
esac

case $post in
  latency)
    for line in ${(f)"$(<$log)"}; do
      [[ $line == (short|long)" at="* ]] && at=${line##*at=}
    done
    printf 'elapsed_ms=%.1f\n' $(((at - t0) * 1000))
    ;;
  eof) ;;
  *)
    wait_log '*END *' 15 || rc_status=3
    ;;
esac
drain
sed -e '/^pid=/d' $log
raw=$(<$dir/out.raw)
bold=0
loop_error=0
bell=0
[[ $raw == *$'\e[1m'* ]] && bold=1
[[ $raw == *"string inserting another one too many times"* ]] && loop_error=1
[[ $raw == *$'\a'* ]] && bell=1
print -r -- "raw bold=$bold loop-error=$loop_error bell=$bell"
exit $rc_status
