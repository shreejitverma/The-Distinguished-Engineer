#!/usr/bin/env bats
# Tests for the initramfs lab: a newc cpio writer and reader, the boot script ordering that
# initramfs-tools builds, a host-runnable model of its /init, and the kernel command line rules.

setup() {
  load ../lib/lab
  L=$BATS_TEST_DIRNAME
  export TMPDIR=$BATS_TEST_TMPDIR
  cd "$BATS_TEST_TMPDIR" || return 1
}

# count_in PATTERN FILE: set COUNT to the number of lines of FILE matching PATTERN (0 when none).
count_in() {
  COUNT=$(grep -c -e "$1" "$2") || true
}

# count_out PATTERN: set COUNT to the number of lines of $output matching PATTERN.
count_out() {
  COUNT=$(grep -c -e "$1" <<<"$output") || true
}

# line_of TEXT FILE: set LINENO_OF to the number of the line of FILE equal to TEXT.
line_of() {
  LINENO_OF=$(awk -v text="$1" '$0 == text { print NR }' "$2")
}

# bytes_at FILE SKIP COUNT: set BYTES to COUNT bytes of FILE starting at SKIP.
bytes_at() {
  BYTES=$(dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null)
}

# script_in DIR NAME PREREQ BODY: write an executable initramfs-tools style boot script.
script_in() {
  mkdir -p "$1"
  {
    # shellcheck disable=SC2016 # the script text is written out, not expanded here
    printf '#!/bin/sh\nPREREQ="%s"\nprereqs() { echo "$PREREQ"; }\n' "$3"
    # shellcheck disable=SC2016 # the script text is written out, not expanded here
    printf 'case $1 in prereqs) prereqs; exit 0 ;; esac\n%s\n' "$4"
  } >"$1/$2"
  chmod +x "$1/$2"
}

# tree_in DIR: lay out a minimal unpacked initramfs with a root that has /sbin/init and /bin/sh.
tree_in() {
  local stage
  for stage in init-top init-premount local-top local-premount local-bottom init-bottom; do
    mkdir -p "$1/scripts/$stage"
  done
  mkdir -p "$1/root/sbin" "$1/root/bin" "$1/conf"
  printf '#!/bin/sh\n' >"$1/root/sbin/init"
  printf '#!/bin/sh\n' >"$1/root/bin/sh"
  chmod +x "$1/root/sbin/init" "$1/root/bin/sh"
}

# order_all DIR: run mkorder.sh on every stage directory of a tree built by tree_in.
order_all() {
  local d
  for d in "$1"/scripts/*; do
    run_lab "$L/mkorder.sh" "$d" "$1/conf/param.conf"
    [ "$status" -eq 0 ]
  done
}

# Manifest used by several tests; the payload is 18 bytes.
manifest_in() {
  printf '#!/bin/sh\necho hi\n' >"$1/init.src"
  printf 'x' >"$1/one"
  cat >"$1/manifest" <<MANIFEST
dir /bin 755
file /init 755 $1/init.src
slink /bin/sh busybox
file /one 644 $1/one
MANIFEST
}

# --- the newc archive ---------------------------------------------------------------------

@test "the writer produces a 624-byte archive that starts with the newc magic and ends 4-aligned" {
  manifest_in "$BATS_TEST_TMPDIR"
  run_lab "$L/cpio-newc.sh" manifest a.cpio
  [ "$status" -eq 0 ]
  # /bin 116 + /init 136 + /bin/sh 128 + /one 120 + trailer 124 bytes
  size=$(wc -c <a.cpio)
  [ "${size##* }" -eq 624 ]
  bytes_at a.cpio 0 6
  [ "$BYTES" = 070701 ]
  # the first header: mode 040755 is 0x41ED, name size 5 for "/bin" plus its NUL
  bytes_at a.cpio 14 8
  [ "$BYTES" = 000041ED ]
  bytes_at a.cpio 94 8
  [ "$BYTES" = 00000005 ]
  bytes_at a.cpio 110 4
  [ "$BYTES" = /bin ]
}

@test "file data starts where the kernel's N_ALIGN says, for every name length" {
  # N_ALIGN(len) = ((len + 1) & ~3) + 2 (init/initramfs.c); data follows the 110-byte header
  # plus N_ALIGN(namesize), where namesize counts the terminating NUL.
  local n name payload at namesize
  for n in 1 2 3 4 5 6 7 8; do
    name=/$(printf '%*s' "$n" '' | tr ' ' n)
    payload=$(printf '%*s' "$n" '' | tr ' ' P)
    printf '%s' "$payload" >"p$n"
    printf 'file %s 644 %s\n' "$name" "$BATS_TEST_TMPDIR/p$n" >"m$n"
    run_lab "$L/cpio-newc.sh" "m$n" "a$n.cpio"
    [ "$status" -eq 0 ]
    namesize=$((${#name} + 1))
    at=$((110 + ((namesize + 1) & ~3) + 2))
    [ "$((at % 4))" -eq 0 ]
    bytes_at "a$n.cpio" "$at" "$n"
    [ "$BYTES" = "$payload" ]
  done
}

@test "the reader lists the writer's archive with types, modes, sizes and a symlink target" {
  manifest_in "$BATS_TEST_TMPDIR"
  run_lab "$L/cpio-newc.sh" manifest a.cpio
  [ "$status" -eq 0 ]
  run_lab "$L/cpio-list.sh" a.cpio
  [ "$status" -eq 0 ]
  [ "$output" = "== cpio at 0
d 755 0 /bin
f 755 18 /init
l 777 7 /bin/sh -> busybox
f 644 1 /one
== trailer at 500" ]
}

@test "concatenated archives with NUL padding and a gzip tail are all listed" {
  # initramfs := ("\0" | cpio_archive | cpio_compressed_archive)* (buffer-format.rst)
  manifest_in "$BATS_TEST_TMPDIR"
  printf 'dir /etc 755\nfile /etc/x 600 %s/one\n' "$BATS_TEST_TMPDIR" >m2
  run_lab "$L/cpio-newc.sh" manifest a.cpio
  [ "$status" -eq 0 ]
  run_lab "$L/cpio-newc.sh" m2 b.cpio
  [ "$status" -eq 0 ]
  gzip -c b.cpio >b.cpio.gz
  {
    cat a.cpio
    printf '\000\000\000\000'
    cat b.cpio.gz
  } >both.img
  run_lab "$L/cpio-list.sh" both.img
  [ "$status" -eq 0 ]
  [ "$output" = "== cpio at 0
d 755 0 /bin
f 755 18 /init
l 777 7 /bin/sh -> busybox
f 644 1 /one
== trailer at 500
== gzip at 628
== cpio at 0
d 755 0 /etc
f 600 1 /etc/x
== trailer at 240" ]
}

@test "two plain archives back to back are two archives, not one" {
  manifest_in "$BATS_TEST_TMPDIR"
  printf 'dir /etc 755\n' >m2
  run_lab "$L/cpio-newc.sh" manifest a.cpio
  [ "$status" -eq 0 ]
  run_lab "$L/cpio-newc.sh" m2 b.cpio
  [ "$status" -eq 0 ]
  cat a.cpio b.cpio >two.img
  run_lab "$L/cpio-list.sh" two.img
  [ "$status" -eq 0 ]
  count_out '^== cpio at'
  [ "$COUNT" -eq 2 ]
  count_out '^== trailer at'
  [ "$COUNT" -eq 2 ]
  printf '%s\n' "$output" | grep -qx '== cpio at 624'
  printf '%s\n' "$output" | grep -qx 'd 755 0 /etc'
}

@test "the reader rejects the old cpio format with the kernel's own message" {
  manifest_in "$BATS_TEST_TMPDIR"
  run_lab "$L/cpio-newc.sh" manifest a.cpio
  [ "$status" -eq 0 ]
  {
    printf '070707'
    tail -c +7 a.cpio
  } >old.img
  run_lab "$L/cpio-list.sh" old.img
  [ "$status" -eq 1 ]
  [ "$output" = "cpio-list.sh: incorrect cpio method used: use -H newc option at offset 0" ]
}

@test "a 0 where a header should be but no magic is 'no cpio magic'; other junk is not an archive" {
  printf '0abcdefghijkl' >nomagic.img
  run_lab "$L/cpio-list.sh" nomagic.img
  [ "$status" -eq 1 ]
  [ "$output" = "cpio-list.sh: no cpio magic at offset 0" ]
  printf 'hello world junk' >junk.img
  run_lab "$L/cpio-list.sh" junk.img
  [ "$status" -eq 1 ]
  [ "$output" = "cpio-list.sh: invalid magic at start of compressed archive at offset 0" ]
}

@test "a header cut short is reported, not skipped" {
  manifest_in "$BATS_TEST_TMPDIR"
  run_lab "$L/cpio-newc.sh" manifest a.cpio
  [ "$status" -eq 0 ]
  head -c 60 a.cpio >short.img
  run_lab "$L/cpio-list.sh" short.img
  [ "$status" -eq 1 ]
  [ "$output" = "== cpio at 0
cpio-list.sh: truncated header at offset 0" ]
}

# --- the kernel command line --------------------------------------------------------------

@test "the kernel splits a command line at unquoted whitespace and strips the quotes" {
  run_lab "$L/kcmdline.sh" 'quiet foo="a b" "bar=1 2" x= =y root=UUID=1234 foo="a b"c'
  [ "$status" -eq 0 ]
  [ "$output" = 'quiet
foo=a b
bar=1 2
x=
=y
root=UUID=1234
foo=a b"c' ]
}

@test "every awk on this machine tokenizes the command line identically" {
  local awks a n=0
  awks=$(lab_awks)
  while IFS= read -r a; do
    AWK="$a" run_lab "$L/kcmdline.sh" 'quiet foo="a b" "bar=1 2" x='
    [ "$status" -eq 0 ]
    [ "$output" = 'quiet
foo=a b
bar=1 2
x=' ]
    n=$((n + 1))
  done <<<"$awks"
  [ "$n" -ge 1 ]
}

@test "a shell word-splitting loop sees four words where the kernel sees three" {
  local line='quiet foo="a b" x'
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'set -f; n=0; for w in $(printf "%s\n" "$1"); do n=$((n + 1)); done; echo "$n"' sh "$line"
  [ "$status" -eq 0 ]
  [ "$output" = 4 ]
  run_lab "$L/kcmdline.sh" "$line"
  count_out ''
  [ "$COUNT" -eq 3 ]
}

# --- boot script ordering -----------------------------------------------------------------

@test "ORDER lists scripts after their prerequisites and skips a prerequisite that is not a script" {
  d=$BATS_TEST_TMPDIR/s
  script_in "$d" a "b" 'echo a'
  script_in "$d" b "" 'echo b'
  script_in "$d" c "a ghost" 'echo c'
  run_lab "$L/mkorder.sh" "$d" "$BATS_TEST_TMPDIR/param.conf"
  [ "$status" -eq 0 ]
  # exactly the three scripts, each followed by the param.conf line
  count_in '[$]{1+"[$]@"}$' "$d/ORDER"
  [ "$COUNT" -eq 3 ]
  count_in 'param.conf' "$d/ORDER"
  [ "$COUNT" -eq 3 ]
  count_in ghost "$d/ORDER"
  [ "$COUNT" -eq 0 ]
  # shellcheck disable=SC2016 # ORDER expands these arguments when sourced
  forward='${1+"$@"}'
  line_of "$d/b $forward" "$d/ORDER"
  pb=$LINENO_OF
  line_of "$d/a $forward" "$d/ORDER"
  pa=$LINENO_OF
  line_of "$d/c $forward" "$d/ORDER"
  pc=$LINENO_OF
  [ -n "$pb" ] && [ -n "$pa" ] && [ -n "$pc" ]
  [ "$pb" -lt "$pa" ]
  [ "$pa" -lt "$pc" ]
  line_of "[ -e $BATS_TEST_TMPDIR/param.conf ] && . $BATS_TEST_TMPDIR/param.conf" "$d/ORDER"
  [ -n "$LINENO_OF" ]
}

@test "bad names, directories, non-executable files and bad syntax are dropped from ORDER" {
  d=$BATS_TEST_TMPDIR/s
  script_in "$d" good "" 'echo good'
  script_in "$d" 'has space' "" 'echo x'
  script_in "$d" noexec "" 'echo x'
  chmod -x "$d/noexec"
  script_in "$d" broken "" 'if then fi ('
  mkdir "$d/adir"
  VERBOSE=y run_lab "$L/mkorder.sh" "$d" "$BATS_TEST_TMPDIR/param.conf"
  [ "$status" -eq 0 ]
  count_in '[$]{1+"[$]@"}$' "$d/ORDER"
  [ "$COUNT" -eq 1 ]
  grep -q '/good [$]{1+"[$]@"}$' "$d/ORDER"
  case $output in *"has space ignored: not alphanumeric"*) ;; *) false ;; esac
  case $output in *"noexec ignored: not executable"*) ;; *) false ;; esac
  case $output in *"broken ignored: bad syntax"*) ;; *) false ;; esac
  case $output in *"adir ignored: a directory"*) ;; *) false ;; esac
}

@test "an ORDER file left from a previous build is never treated as a script" {
  d=$BATS_TEST_TMPDIR/s
  script_in "$d" only "" 'echo only'
  run_lab "$L/mkorder.sh" "$d" "$BATS_TEST_TMPDIR/param.conf"
  [ "$status" -eq 0 ]
  first=$(<"$d/ORDER")
  run_lab "$L/mkorder.sh" "$d" "$BATS_TEST_TMPDIR/param.conf"
  [ "$status" -eq 0 ]
  second=$(<"$d/ORDER")
  [ "$second" = "$first" ]
  count_in ORDER "$d/ORDER"
  [ "$COUNT" -eq 0 ]
}

# --- the /init model ----------------------------------------------------------------------

@test "a boot runs every stage in order, and scripts run in prerequisite order inside a stage" {
  t=$BATS_TEST_TMPDIR/t
  tree_in "$t"
  script_in "$t/scripts/init-top" udev "" 'echo "script: udev"'
  script_in "$t/scripts/init-top" blacklist "udev" 'echo "script: blacklist"'
  order_all "$t"
  run_lab "$L/initsim.sh" run "$t" 'quiet root=/dev/sda1 rootfstype=ext4,tmpfs rootdelay=5'
  [ "$status" -eq 0 ]
  [ "$output" = "stage: init-top
script: udev
script: blacklist
stage: init-premount
stage: local-top
stage: local-premount
mountroot: /dev/sda1 type=ext4 flags=-o ro ro=y delay=5
stage: local-bottom
stage: init-bottom
exec: run-init $t/root /sbin/init" ]
}

@test "a child script cannot change a boot variable, but writing /conf/param.conf can" {
  t=$BATS_TEST_TMPDIR/t
  tree_in "$t"
  printf '#!/bin/sh\n' >"$t/root/bin/other"
  chmod +x "$t/root/bin/other"
  # the assignment dies with the child process; only the file the init shell sources survives
  script_in "$t/scripts/init-premount" lost "" 'init=/bin/lost'
  script_in "$t/scripts/init-premount" kept "lost" "echo init=/bin/other >$t/conf/param.conf"
  order_all "$t"
  run_lab "$L/initsim.sh" run "$t" 'root=/dev/sda1'
  [ "$status" -eq 0 ]
  [ "${output##*$'\n'}" = "exec: run-init $t/root /bin/other" ]
}

@test "break= stops at the named stage and panic= turns the stop into a reboot" {
  t=$BATS_TEST_TMPDIR/t
  tree_in "$t"
  order_all "$t"
  run_lab "$L/initsim.sh" run "$t" 'break=premount,bottom root=/dev/sda1'
  [ "$status" -eq 0 ]
  count_out '^break: '
  [ "$COUNT" -eq 2 ]
  printf '%s\n' "$output" | grep -qx 'break: premount'
  printf '%s\n' "$output" | grep -qx 'break: bottom'
  printf '%s\n' "$output" | grep -qx 'panic: would spawn a shell'
  run_lab "$L/initsim.sh" run "$t" 'break panic=5 root=/dev/sda1'
  [ "$status" -eq 3 ]
  [ "$output" = "stage: init-top
break: premount
panic: Spawning shell within the initramfs
panic: reboot-after 5" ]
}

@test "bare break means premount, and break names are matched whole" {
  t=$BATS_TEST_TMPDIR/t
  tree_in "$t"
  order_all "$t"
  run_lab "$L/initsim.sh" run "$t" 'break root=/dev/sda1'
  printf '%s\n' "$output" | grep -qx 'break: premount'
  run_lab "$L/initsim.sh" run "$t" 'break=mountroot_x root=/dev/sda1'
  count_out '^break: '
  [ "$COUNT" -eq 0 ]
}

@test "when init= is missing the model falls back through the kernel's own list" {
  t=$BATS_TEST_TMPDIR/t
  tree_in "$t"
  order_all "$t"
  run_lab "$L/initsim.sh" run "$t" 'init=/nonexistent root=/dev/sda1'
  [ "$status" -eq 0 ]
  [ "${output##*$'\n'}" = "exec: run-init $t/root /sbin/init" ]
  case $output in *"Target filesystem doesn't have requested /nonexistent."*) ;; *) false ;; esac
  # without /sbin/init the next candidates are /etc/init, /bin/init, then /bin/sh
  chmod -x "$t/root/sbin/init"
  run_lab "$L/initsim.sh" run "$t" 'init=/nonexistent root=/dev/sda1'
  [ "${output##*$'\n'}" = "exec: run-init $t/root /bin/sh" ]
  chmod -x "$t/root/bin/sh"
  run_lab "$L/initsim.sh" run "$t" 'init=/nonexistent root=/dev/sda1'
  [ "$status" -eq 1 ]
  case $output in *"panic: No init found. Try passing init= bootarg."*) ;; *) false ;; esac
}

@test "rootfstype drops tmpfs from the list, and a rootdelay with letters is ignored" {
  t=$BATS_TEST_TMPDIR/t
  tree_in "$t"
  order_all "$t"
  run_lab "$L/initsim.sh" run "$t" 'root=/dev/sda1 rootfstype=ext4,tmpfs,xfs rootdelay=1.5'
  printf '%s\n' "$output" | grep -qx 'mountroot: /dev/sda1 type=ext4,xfs flags=-o ro ro=y delay=1.5'
  run_lab "$L/initsim.sh" run "$t" 'root=/dev/sda1 rootdelay=5s rw'
  printf '%s\n' "$output" | grep -qx 'mountroot: /dev/sda1 type=auto flags=-o ro ro=n delay=none'
}

@test "a missing root directory is a panic" {
  t=$BATS_TEST_TMPDIR/t
  tree_in "$t"
  order_all "$t"
  mv "$t/root" "$t/root.gone"
  run_lab "$L/initsim.sh" run "$t" 'root=/dev/nope'
  [ "$status" -eq 1 ]
  case $output in *"panic: ALERT!  /dev/nope does not exist.  Dropping to a shell!"*) ;; *) false ;; esac
}

@test "a command line word with a glob character is expanded by the init loop, except in native zsh" {
  t=$BATS_TEST_TMPDIR/t
  tree_in "$t"
  order_all "$t"
  # a file in the working directory whose name is a valid parameter: the pattern b* selects it
  : >"$t/break=bottom"
  run_lab "$L/initsim.sh" run "$t" 'root=/dev/sda1 b*'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh)
      # zsh does not pathname-expand the result of a command substitution unless GLOB_SUBST is set
      count_out '^break: '
      [ "$COUNT" -eq 0 ]
      ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      printf '%s\n' "$output" | grep -qx 'break: bottom'
      ;;
    *) false ;;
  esac
  # the guard in the real script's helpers (set -f) removes the effect in every shell
  run_lab "$L/initsim.sh" run -f "$t" 'root=/dev/sda1 b*'
  count_out '^break: '
  [ "$COUNT" -eq 0 ]
}

@test "panic= maps to an action exactly as initramfs-tools' panic() does" {
  run_lab "$L/initsim.sh" panic-action -1
  [ "$output" = reboot-now ]
  run_lab "$L/initsim.sh" panic-action 0
  [ "$output" = forever ]
  run_lab "$L/initsim.sh" panic-action 5
  [ "$output" = "reboot-after 5" ]
  run_lab "$L/initsim.sh" panic-action 1.5
  [ "$output" = "reboot-after 1.5" ]
  run_lab "$L/initsim.sh" panic-action abc
  [ "$output" = forever ]
  run_lab "$L/initsim.sh" panic-action -x
  [ "$output" = forever ]
}

@test "root= given as a device number is rewritten to /dev/block/MAJOR:MINOR" {
  run_lab "$L/initsim.sh" parse-numeric 0801
  [ "$output" = /dev/block/8:1 ]
  run_lab "$L/initsim.sh" parse-numeric 0301
  [ "$output" = /dev/block/3:1 ]
  run_lab "$L/initsim.sh" parse-numeric 8:1
  [ "$output" = /dev/block/8:1 ]
  run_lab "$L/initsim.sh" parse-numeric /dev/sda1
  [ "$output" = /dev/sda1 ]
  # any string of hex digits is a device number, even one meant as a label
  run_lab "$L/initsim.sh" parse-numeric cafe
  [ "$output" = /dev/block/202:254 ]
}

@test "list_filter_out removes matching items from a comma list and never pathname-expands them" {
  run_lab "$L/initsim.sh" filter-out ext4,tmpfs,xfs tmpfs
  [ "$output" = ext4,xfs ]
  run_lab "$L/initsim.sh" filter-out 'ext4,*tmpfs*,xfs' '*tmpfs*'
  [ "$output" = ext4,xfs ]
  : >ext4
  run_lab "$L/initsim.sh" filter-out '*,ext4' tmpfs
  [ "$output" = '*,ext4' ]
}

# --- the shell the initramfs runs ---------------------------------------------------------

@test "a missing file given to . aborts a POSIX shell, so a missing conf file ends PID 1" {
  # POSIX.1-2024 XCU 2.15 (dot): "If no readable file is found, a non-interactive shell shall abort"
  run_lab_c '. ./missing_conf_file; echo after-dot'
  case $(lab_shell_family) in
    bash)
      # bash continues unless it runs in POSIX mode (as sh, or with --posix)
      run_lab_c '[ -o posix ]'
      if [ "$status" -eq 0 ]; then
        run_lab_c '. ./missing_conf_file; echo after-dot'
        [ "$status" -ne 0 ]
        case $output in *after-dot*) false ;; *) ;; esac
      else
        run_lab_c '. ./missing_conf_file; echo after-dot'
        [ "$status" -eq 0 ]
        case $output in *after-dot) ;; *) false ;; esac
      fi
      ;;
    zsh)
      [ "$status" -eq 0 ]
      case $output in *after-dot) ;; *) false ;; esac
      ;;
    zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -ne 0 ]
      case $output in *after-dot*) false ;; *) ;; esac
      ;;
    *) false ;;
  esac
}
