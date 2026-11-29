#!/bin/sh
# glossary-probe.sh MODE [ARG]: compute the fact behind one glossary term and print it as key=value text.
# Every value is computed by the shell and utilities under test; nothing printed here is a constant.
# Modes: status, params, fields, assign SPECIAL|REGULAR, abort SPECIAL|REGULAR, ids, fd, links, fifo,
# env, reserved, zombie, orphan.
# Scratch files live under ${TMPDIR:-.}; the script removes only the directory it made itself.

mode=${1-}

scratch() {
  d=$(mktemp -d "${TMPDIR:-.}/glossary.XXXXXX") || exit 99
}

# The wait status of a child killed by SIGKILL, a non-executable file, a missing command, and exit 3.
probe_status() {
  scratch
  : >"$d/plain"
  chmod -x "$d/plain"
  {
    "$d/plain"
    notexec=$?
    nosuchcommand-glossary-probe
    notfound=$?
    /bin/sh -c 'kill -KILL $$'
    killed=$?
    /bin/sh -c 'exit 3'
    plain=$?
  } 2>/dev/null
  rm -rf "$d"
  printf 'notexec=%s notfound=%s killed=%s plain=%s\n' "$notexec" "$notfound" "$killed" "$plain"
}

# Null, empty and unset are three states; the colon forms treat empty like unset.
probe_params() {
  unset u
  e=
  printf 'u-=%s u:-=%s e-=[%s] e:-=%s u+=[%s] e+=%s e:+=[%s] len=%s\n' \
    "${u-d}" "${u:-d}" "${e-d}" "${e:-d}" "${u+s}" "${e+s}" "${e:+s}" "${#e}"
}

# Quoting decides how many fields an expansion yields; splitting only happens on unquoted expansions.
probe_fields() {
  x='a  b'
  # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the thing being measured
  set -- $x
  unquoted=$#
  set -- "$x"
  quoted=$#
  set -- 'a b' c
  set -- "$@"
  at=$#
  set -- "$*"
  star=$#
  set --
  set -- x "$@"
  empty_at=$#
  y=a:b:c
  IFS=:
  # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the thing being measured
  set -- $y
  unset IFS
  colon=$#
  printf 'unquoted=%s quoted=%s at=%s star=%s empty_at=%s colon=%s\n' "$unquoted" "$quoted" "$at" "$star" "$empty_at" "$colon"
}

# An assignment before a special built-in affects the current environment; before a regular one it does not.
probe_assign() {
  unset v
  case ${1-} in
    SPECIAL) v=1 : ;;
    REGULAR) v=1 true ;;
    *) exit 2 ;;
  esac
  printf '%s v=%s\n' "$1" "${v-unset}"
}

# An error in a special built-in aborts a non-interactive shell; the same error in a regular one does not.
# shellcheck disable=SC1091 # the file is deliberately missing; its failure is the probe
abort_special() { . "$d/missing" 2>/dev/null; }

# shellcheck disable=SC2164 # the failing cd is the probe; the script must continue
abort_regular() { cd "$d/missing" 2>/dev/null; }

probe_abort() {
  scratch
  rm -rf "$d"
  printf 'before\n'
  case ${1-} in
    SPECIAL) abort_special ;;
    REGULAR) abort_regular ;;
    *) exit 2 ;;
  esac
  printf 'after\n'
}

# $$ is the invoked shell's pid even in a subshell; a child process has its own.
probe_ids() {
  main=$$
  sub=$( (echo $$) )
  child=$(/bin/sh -c 'echo $$')
  if [ "$main" = "$sub" ]; then same=yes; else same=no; fi
  if [ "$main" = "$child" ]; then kid=same; else kid=different; fi
  printf 'subshell_pid_same=%s child_pid=%s\n' "$same" "$kid"
}

# Duplicated descriptors share one open file description (one offset); a second open gets its own.
probe_fd() {
  scratch
  printf 'one\ntwo\nthree\n' >"$d/data"
  exec 3<"$d/data"
  exec 4<&3
  exec 5<"$d/data"
  read -r a <&3
  read -r b <&4
  read -r c <&5
  exec 3<&- 4<&- 5<&-
  rm -rf "$d"
  printf 'fd3=%s dup_fd4=%s open_fd5=%s\n' "$a" "$b" "$c"
}

# A hard link is a second directory entry for one inode; a symlink is a file whose content is a path.
probe_links() {
  scratch
  printf 'data\n' >"$d/orig"
  ln "$d/orig" "$d/hard"
  ln -s "$d/orig" "$d/soft"
  # shellcheck disable=SC2012 # the inode number is the datum; find cannot print it portably
  ls -i "$d/orig" | {
    read -r i1 _
    # shellcheck disable=SC2012 # same reason as above
    ls -i "$d/hard" | {
      read -r i2 _
      if [ "$i1" = "$i2" ]; then echo "hard_inode=same"; else echo "hard_inode=different"; fi
    }
  }
  if [ -L "$d/soft" ]; then s=symlink; else s=not-symlink; fi
  if [ -L "$d/hard" ]; then h=symlink; else h=not-symlink; fi
  rm "$d/orig"
  if [ -e "$d/hard" ]; then hd=alive; else hd=gone; fi
  if [ -e "$d/soft" ]; then sd=alive; else sd=dangling; fi
  if [ -L "$d/soft" ]; then sl=still-a-link; else sl=gone; fi
  rm -rf "$d"
  printf 'soft=%s hard=%s after_rm_hard=%s soft=%s soft_entry=%s\n' "$s" "$h" "$hd" "$sd" "$sl"
}

# A FIFO is a file type with a name; test -p sees it, test -f does not.
probe_fifo() {
  scratch
  mkfifo "$d/f"
  if [ -p "$d/f" ]; then p=yes; else p=no; fi
  if [ -f "$d/f" ]; then r=yes; else r=no; fi
  rm -rf "$d"
  printf 'fifo=%s regular=%s\n' "$p" "$r"
}

# Only exported variables reach a child's environment; an assignment prefix reaches it for one command only.
probe_env() {
  unset shellonly exported prefix
  # shellcheck disable=SC2034 # deliberately never exported; the probe shows it is absent from the child
  shellonly=1
  exported=2
  export exported
  seen=$(prefix=3 /usr/bin/env | grep -c '^\(shellonly\|exported\|prefix\)=')
  names=$(prefix=3 /usr/bin/env | grep '^\(shellonly\|exported\|prefix\)=' | sort | tr '\n' ' ')
  after=${prefix-unset}
  printf 'count=%s names=%safter_prefix=%s\n' "$seen" "$names" "$after"
}

# A reserved word is recognized only unquoted in command position; a built-in name works quoted.
probe_reserved() {
  eval "'if' true" >/dev/null 2>&1
  quoted_if=$?
  eval "'true'" >/dev/null 2>&1
  quoted_true=$?
  eval 'if true; then echo ok; fi' >/dev/null 2>&1
  bare_if=$?
  printf 'quoted_if=%s quoted_true=%s bare_if=%s\n' "$quoted_if" "$quoted_true" "$bare_if"
}

# stat_of PID: print the process state letter(s) from the kernel (/proc on Linux, ps elsewhere).
stat_of() {
  if [ -r "/proc/$1/stat" ]; then
    sed 's/^[0-9]* (.*) //' "/proc/$1/stat" | cut -c1
  else
    ps -o stat= -p "$1" 2>/dev/null | cut -c1
  fi
}

ppid_of() {
  if [ -r "/proc/$1/stat" ]; then
    sed 's/^[0-9]* (.*) [A-Za-z] //' "/proc/$1/stat" | cut -d' ' -f1
  else
    ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '
  fi
}

# A child that exited and was never waited for stays a zombie (state Z) while its parent lives.
probe_zombie() {
  scratch
  # The parent starts a child that exits at once, records its pid, then execs a program that never waits.
  (
    /bin/sh -c 'exit 0' &
    echo $! >"$d/pid"
    exec /bin/sleep 3
  ) &
  holder=$!
  n=0
  while [ ! -s "$d/pid" ] && [ "$n" -lt 30 ]; do
    /bin/sleep 0.1
    n=$((n + 1))
  done
  read -r pid <"$d/pid"
  n=0
  state=$(stat_of "$pid")
  while [ "$state" != Z ] && [ "$n" -lt 20 ]; do
    /bin/sleep 0.1
    n=$((n + 1))
    state=$(stat_of "$pid")
  done
  wait "$holder"
  after=$(stat_of "$pid")
  rm -rf "$d"
  printf 'while_parent_lives=%s after_parent_exits=%s\n' "$state" "${after:-reaped}"
}

# A child whose parent exits is re-parented: its parent pid changes.
probe_orphan() {
  scratch
  (
    /bin/sleep 3 &
    child=$!
    parent=$(ppid_of "$child")
    echo "$child $parent" >"$d/ids"
  )
  n=0
  while [ ! -s "$d/ids" ] && [ "$n" -lt 30 ]; do
    /bin/sleep 0.1
    n=$((n + 1))
  done
  read -r pid parent <"$d/ids"
  now=$(ppid_of "$pid")
  kill "$pid" 2>/dev/null
  rm -rf "$d"
  if [ "$now" = "$parent" ]; then echo "reparented=no"; else echo "reparented=yes"; fi
}

case $mode in
  status) probe_status ;;
  params) probe_params ;;
  fields) probe_fields ;;
  assign) probe_assign "${2-}" ;;
  abort) probe_abort "${2-}" ;;
  ids) probe_ids ;;
  fd) probe_fd ;;
  links) probe_links ;;
  fifo) probe_fifo ;;
  env) probe_env ;;
  reserved) probe_reserved ;;
  zombie) probe_zombie ;;
  orphan) probe_orphan ;;
  *)
    echo "usage: glossary-probe.sh status|params|fields|assign K|abort K|ids|fd|links|fifo|env|reserved|zombie|orphan" >&2
    exit 2
    ;;
esac
