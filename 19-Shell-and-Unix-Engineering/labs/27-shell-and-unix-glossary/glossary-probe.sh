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
  l1=$(ls -i "$d/orig") || exit 99
  # shellcheck disable=SC2012 # same reason as above
  l2=$(ls -i "$d/hard") || exit 99
  read -r i1 _ <<EOF
$l1
EOF
  read -r i2 _ <<EOF
$l2
EOF
  if [ "$i1" = "$i2" ]; then echo "hard_inode=same"; else echo "hard_inode=different"; fi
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
  envout=$(prefix=3 /usr/bin/env) || exit 99
  seen=0
  in_exported='' in_prefix='' in_shellonly=''
  while IFS= read -r line; do
    case $line in
      exported=*) in_exported="$line " ;;
      prefix=*) in_prefix="$line " ;;
      shellonly=*) in_shellonly="$line " ;;
      *) continue ;;
    esac
    seen=$((seen + 1))
  done <<EOF
$envout
EOF
  names=$in_exported$in_prefix$in_shellonly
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

# proc_fields PID: print the /proc/PID/stat fields after the command name (state first, then ppid).
# The name sits in parentheses and may itself hold ") ", so strip through the last one.
proc_fields() {
  # The braces put stderr on /dev/null before the open: a process can exit between the -r test
  # and this read, and the shell would report the failed redirection on the old stderr.
  { read -r line <"/proc/$1/stat"; } 2>/dev/null || return 1
  printf '%s\n' "${line##*") "}"
}

# stat_of PID: print the process state letter from the kernel (/proc on Linux, ps elsewhere),
# or nothing once the process is gone.
stat_of() {
  if [ -r "/proc/$1/stat" ]; then
    f=$(proc_fields "$1") || return 0
  else
    f=$(ps -o stat= -p "$1" 2>/dev/null) || return 0
    f=${f#"${f%%[! ]*}"}
  fi
  printf '%.1s\n' "$f"
}

# ppid_of PID: print the parent pid of PID, or nothing once the process is gone.
ppid_of() {
  if [ -r "/proc/$1/stat" ]; then
    f=$(proc_fields "$1") || return 0
    f=${f#* }
    printf '%s\n' "${f%% *}"
  else
    f=$(ps -o ppid= -p "$1" 2>/dev/null) || return 0
    printf '%s\n' "${f##* }"
  fi
}

# is_sleep PID: succeed once PID runs the sleep program (the parent shell has exec'd).
is_sleep() {
  if [ -r "/proc/$1/comm" ]; then
    read -r comm <"/proc/$1/comm" || return 1
  else
    comm=$(ps -o comm= -p "$1" 2>/dev/null) || return 1
  fi
  case $comm in
    sleep | */sleep) return 0 ;;
    *) return 1 ;;
  esac
}

# A child that exited and was never waited for stays a zombie (state Z) while its parent lives.
# Every step waits for an observed state rather than a fixed time, so load cannot reorder them:
# the child is killed only after its parent has exec'd sleep, because a shell still running
# there would reap it.
probe_zombie() {
  scratch
  # The parent starts a child, records its pid, then execs a program that never waits.
  (
    /bin/sleep 30 &
    echo $! >"$d/pid"
    exec /bin/sleep 30
  ) &
  holder=$!
  n=0
  until [ -s "$d/pid" ] && is_sleep "$holder"; do
    [ "$n" -lt 100 ] || break
    /bin/sleep 0.1
    n=$((n + 1))
  done
  read -r pid <"$d/pid"
  kill "$pid"
  n=0
  state=$(stat_of "$pid")
  while [ "$state" != Z ] && [ "$n" -lt 100 ]; do
    /bin/sleep 0.1
    n=$((n + 1))
    state=$(stat_of "$pid")
  done
  # The parent goes away; init or the nearest subreaper adopts the zombie and reaps it.
  kill "$holder"
  wait "$holder" 2>/dev/null
  n=0
  after=$(stat_of "$pid")
  while [ -n "$after" ] && [ "$n" -lt 100 ]; do
    /bin/sleep 0.1
    n=$((n + 1))
    after=$(stat_of "$pid")
  done
  rm -rf "$d"
  printf 'while_parent_lives=%s after_parent_exits=%s\n' "$state" "${after:-reaped}"
}

# A child whose parent exits is re-parented: its parent pid changes.
# The parent is an asynchronous subshell, which every shell forks (ksh93 runs a plain ( ... )
# in its own process without forking, so the sleep's parent would be the shell itself).
probe_orphan() {
  scratch
  (
    /bin/sleep 3 &
    child=$!
    parent=$(ppid_of "$child")
    echo "$child $parent" >"$d/ids"
  ) &
  wait "$!"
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
