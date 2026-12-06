#!/bin/sh
# unix_probe.sh MODE - small probes behind the Unix Systems Questions note.
# Every mode prints key=value lines computed from what the shell and the kernel really did.
# Scratch files live in a directory made by mktemp -d under $TMPDIR, which the caller must set.
# shellcheck disable=SC2012,SC2312 # POSIX ls -l and ls -i are the portable way to read link counts, inodes and mode strings; each probe line prints a command's output on purpose

mode=${1:-}
w=

cleanup() {
  if [ -n "$w" ]; then
    chmod -R u+rwx "$w" 2>/dev/null
    rm -rf "$w"
  fi
}
trap cleanup EXIT

mkscratch() {
  w=$(mktemp -d "${TMPDIR:?TMPDIR must name a scratch parent}/usq.XXXXXX") || exit 2
  cd "$w" || exit 2
}

# yn CMD...: print yes if the command succeeds, else no.
yn() {
  if "$@"; then echo yes; else echo no; fi
}

# commas FILE: file contents with newlines turned into commas, so one line shows the whole file.
commas() {
  tr '\n' ',' <"$1"
}

# leak_case NAME BG_REDIRECT: background job that holds (leak) or drops (close) the pipe's write end.
leak_case() {
  log=$w/log.$1
  : >"$log"
  if [ "$1" = leak ]; then
    {
      (
        exec 3>&1
        echo bg-exit >>"$log"
        exec 3>&-
      ) &
      echo hi
    } | {
      cat >/dev/null
      echo eof-seen >>"$log"
    }
  else
    mkfifo "$w/release" "$w/done" || return 1
    # The job execs a fresh sh with stdout on /dev/null: a shell can keep a close-on-exec copy
    # of the pipe in its own subshell (mksh R59 saves it at fd 14), so only an exec drops it.
    # shellcheck disable=SC2016 # the inner sh expands its own positional parameters
    job='IFS= read -r release <"$1" && [ "$release" = release ] && echo bg-exit >>"$2" &&
      printf "%s\n" done >"$3"'
    {
      (exec /bin/sh -c "$job" sh "$w/release" "$log" "$w/done" >/dev/null) &
      echo hi
    } | {
      cat >/dev/null
      echo eof-seen >>"$log"
      printf '%s\n' release >"$w/release"
      IFS= read -r ack <"$w/done" && [ "$ack" = 'done' ]
    }
  fi
  order=$(commas "$log") || return 1
  printf '%s_order=%s\n' "$1" "$order"
}

case $mode in
  redir-order)
    mkscratch
    emit() {
      echo out
      echo err >&2
    }
    # the group's own stdout file stands in for the terminal
    { emit >"$w/a" 2>&1; } >"$w/a.term"
    printf 'stdout_then_dup_file=%s\n' "$(commas "$w/a")"
    printf 'stdout_then_dup_terminal=%s\n' "$(commas "$w/a.term")"
    # shellcheck disable=SC2069 # stderr copied before stdout moves is the order under test
    { emit 2>&1 >"$w/b"; } >"$w/b.term"
    printf 'dup_then_stdout_file=%s\n' "$(commas "$w/b")"
    printf 'dup_then_stdout_terminal=%s\n' "$(commas "$w/b.term")"
    ;;
  dup-offset)
    mkscratch
    exec 3>"$w/dup"
    exec 4>&3
    printf aaa >&3
    printf bbb >&4
    exec 3>&- 4>&-
    printf 'dup_shares_offset=%s\n' "$(cat "$w/dup")"
    exec 3>"$w/two"
    exec 4<>"$w/two"
    printf aaa >&3
    printf bbb >&4
    exec 3>&- 4>&-
    printf 'second_open_own_offset=%s\n' "$(cat "$w/two")"
    ;;
  unlink-open)
    mkscratch
    printf 'payload\n' >"$w/f"
    exec 3<"$w/f"
    rm "$w/f"
    printf 'name_after_rm=%s\n' "$(if [ -e "$w/f" ]; then echo present; else echo gone; fi)"
    printf 'read_via_open_fd=%s\n' "$(cat <&3)"
    exec 3<&-
    ;;
  links)
    mkscratch
    printf 'x\n' >"$w/h1"
    ln "$w/h1" "$w/h2"
    printf 'link_count_after_ln=%s\n' "$(ls -l "$w/h1" | awk '{ print $2 }')"
    rm "$w/h1"
    printf 'link_count_after_rm=%s\n' "$(ls -l "$w/h2" | awk '{ print $2 }')"
    printf 'hard_link_content=%s\n' "$(cat "$w/h2")"
    ln -s "$w/h2" "$w/sym"
    rm "$w/h2"
    printf 'symlink_is_link=%s\n' "$(yn [ -L "$w/sym" ])"
    printf 'symlink_target_exists=%s\n' "$(yn [ -e "$w/sym" ])"
    ;;
  append-vs-offset)
    mkscratch
    exec 3>"$w/ap" 4>>"$w/ap"
    printf 1111 >&3
    printf 22 >&4
    printf 33 >&3
    exec 3>&- 4>&-
    printf 'o_append_fd=%s\n' "$(cat "$w/ap")"
    # shellcheck disable=SC2094 # two descriptors on one file is the point
    exec 3>"$w/plain" 4<>"$w/plain"
    printf 1111 >&3
    printf 22 >&4
    printf 33 >&3
    exec 3>&- 4>&-
    printf 'plain_fd=%s\n' "$(cat "$w/plain")"
    ;;
  truncate-before-run)
    mkscratch
    printf 'data\n' >"$w/t"
    # shellcheck disable=SC2094 # reading and writing one file in one command is the point
    wc -c <"$w/t" >"$w/t"
    printf 'wc_count_written_to_input=%s\n' "$(tr -d ' \n' <"$w/t")"
    ;;
  rename-vs-truncate)
    mkscratch
    printf 'old-contents\n' >"$w/cfg"
    exec 3<"$w/cfg"
    printf 'new-contents\n' >"$w/cfg.tmp"
    ino_tmp=$(ls -i "$w/cfg.tmp" | awk '{ print $1 }')
    mv "$w/cfg.tmp" "$w/cfg"
    ino_cfg=$(ls -i "$w/cfg" | awk '{ print $1 }')
    printf 'inode_follows_rename=%s\n' "$(yn [ "$ino_tmp" = "$ino_cfg" ])"
    printf 'reader_opened_before_rename=%s\n' "$(cat <&3)"
    printf 'path_after_rename=%s\n' "$(cat "$w/cfg")"
    exec 3<&-
    printf 'old-contents\n' >"$w/cfg2"
    exec 3<"$w/cfg2"
    : >"$w/cfg2"
    printf 'reader_after_in_place_truncate=<%s>\n' "$(cat <&3)"
    exec 3<&-
    ;;
  dir-perms)
    mkscratch
    mkdir "$w/d"
    printf x >"$w/d/ro"
    chmod 444 "$w/d/ro"
    rm -f "$w/d/ro" 2>/dev/null
    printf 'readonly_file_in_writable_dir_removed=%s\n' "$(yn [ ! -e "$w/d/ro" ])"
    printf x >"$w/d/keep"
    chmod 555 "$w/d"
    rm -f "$w/d/keep" 2>/dev/null
    printf 'file_in_readonly_dir_removed=%s\n' "$(yn [ ! -e "$w/d/keep" ])"
    printf 'euid_is_root=%s\n' "$(yn [ "$(id -u)" -eq 0 ])"
    ;;
  umask-modes)
    mkscratch
    (
      umask 077
      : >"$w/f077"
      mkdir "$w/d077"
    )
    (
      umask 022
      : >"$w/f022"
      mkdir "$w/d022"
    )
    for n in f077 d077 f022 d022; do
      printf 'mode_%s=%s\n' "$n" "$(ls -ld "$w/$n" | cut -c1-10)"
    done
    ;;
  sticky-bit)
    mkscratch
    mkdir "$w/shared"
    chmod 1777 "$w/shared"
    printf 'mode_shared=%s\n' "$(ls -ld "$w/shared" | cut -c1-10)"
    ;;
  pipe-eof)
    mkscratch
    leak_case leak
    leak_case close
    ;;
  pipeline-subshell)
    v=unchanged
    # shellcheck disable=SC2030 # the point is whether the last stage assigns in this shell
    printf hello | read -r v
    # shellcheck disable=SC2031 # same reason
    printf 'last_stage_assignment=%s\n' "$v"
    ;;
  child-isolation)
    mkscratch
    before=$(pwd -P)
    (cd / || exit 2)
    printf 'cwd_after_subshell_cd_unchanged=%s\n' "$(yn [ "$(pwd -P)" = "$before" ])"
    /bin/sh -c 'cd /'
    printf 'cwd_after_child_process_cd_unchanged=%s\n' "$(yn [ "$(pwd -P)" = "$before" ])"
    # shellcheck disable=SC2030 # the assignment is meant to stay in the subshell
    (CHILD_ONLY=1)
    # shellcheck disable=SC2031 # same reason
    printf 'subshell_variable_visible=%s\n' "${CHILD_ONLY-unset}"
    m1=$(umask)
    (umask 077)
    printf 'umask_after_subshell_unchanged=%s\n' "$(yn [ "$(umask)" = "$m1" ])"
    EXPORTED_VAR=yes
    export EXPORTED_VAR
    # shellcheck disable=SC2034 # deliberately not exported: the child must not see it
    PRIVATE_VAR=yes
    # shellcheck disable=SC2016 # the expansion belongs to the child shell
    printf 'exported_seen_by_child=%s\n' "$(/bin/sh -c 'echo ${EXPORTED_VAR-unset}')"
    # shellcheck disable=SC2016 # the expansion belongs to the child shell
    printf 'unexported_seen_by_child=%s\n' "$(/bin/sh -c 'echo ${PRIVATE_VAR-unset}')"
    ;;
  exec-same-pid)
    outer=$$
    exec /bin/sh -c "[ \$\$ -eq $outer ] && echo exec_keeps_pid=yes || echo exec_keeps_pid=no"
    ;;
  spawn-new-pid)
    mkscratch
    outer=$$
    # shellcheck disable=SC2016 # the expansion belongs to the child shell
    /bin/sh -c 'echo "$$ $PPID"; :' >"$w/ids"
    read -r cpid cppid <"$w/ids"
    printf 'child_pid_differs=%s\n' "$(yn [ "$cpid" != "$outer" ])"
    printf 'child_ppid_is_parent=%s\n' "$(yn [ "$cppid" = "$outer" ])"
    ;;
  kill-zero)
    /bin/sleep 5 &
    pid=$!
    printf 'kill0_while_running=%s\n' "$(yn kill -0 "$pid")"
    {
      kill -KILL "$pid"
      wait "$pid"
    } 2>/dev/null
    printf 'kill0_after_reap=%s\n' "$(yn kill -0 "$pid" 2>/dev/null)"
    ;;
  *)
    printf 'usage: unix_probe.sh MODE\n' >&2
    exit 2
    ;;
esac
