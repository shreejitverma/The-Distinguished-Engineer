#!/usr/bin/env bats
# Tests for the cloud-init and User Data lab: models of how cloud-init types user data, builds
# the runcmd script, runs scripts_user, and implements cloud-init-per; a C probe of execve(2);
# and a probe of which bash-isms the shell behind "#!/bin/sh" accepts.
# The models mirror cloud-init 26.2 source; nothing here runs cloud-init itself.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  PROBE=$BATS_TEST_TMPDIR/execprobe
  TAB=$(printf '\t')
  export PER_ONCE_DIR=$BATS_TEST_TMPDIR/sem
  export PER_INSTANCE_DIR=$BATS_TEST_TMPDIR/instance-1/sem
}

# build_probe: compile execprobe.c; a missing compiler fails the test.
build_probe() {
  "${CC:-cc}" -Wall -Wextra -Werror -o "$PROBE" "$LAB/execprobe.c"
}

# type_of BYTES: write BYTES (printf %b escapes) to a file and run the typing model on it.
type_of() {
  printf '%b' "$1" >"$BATS_TEST_TMPDIR/blob"
  run_lab "$LAB/userdata-type.sh" "$BATS_TEST_TMPDIR/blob"
  [ "$status" -eq 0 ]
}

# shellify_to FILE: run the shellify model on $BATS_TEST_TMPDIR/items and save the script as FILE.
shellify_to() {
  run_lab "$LAB/shellify.sh" <"$BATS_TEST_TMPDIR/items"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$1"
}

# run_direct FILE: have the shell under test run FILE as a command, as "./FILE" would.
run_direct() {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1"' sh "$1"
}

# expect_shell_fallback FILE OUTPUT: run FILE as a command and assert the shell's ENOEXEC fallback
# ran it (status 0, stdout OUTPUT). ksh93u+m 1.0.10 is the measured exception: its fallback
# corrupts the heap, and the outcome depends on the memory layout, which the environment's size
# changes. Measured on Debian 13 aarch64: under bats it ran the file (status 0); from a plain
# bash with a 152-byte environment it aborted in realloc() (SIGABRT, status 134 to the parent);
# with a 1600-byte variable added it died of SIGSEGV (139) with no output. Those three are accepted.
expect_shell_fallback() {
  run_direct "$1"
  case $(lab_shell_version) in
    *93u+m*)
      case $status in
        0) [ "$output" = "$2" ] ;;
        134)
          case $output in
            *"realloc(): invalid pointer"*) ;;
            *) false ;;
          esac
          ;;
        139) [ -z "$output" ] ;;
        *) false ;;
      esac
      ;;
    *)
      [ "$status" -eq 0 ]
      [ "$output" = "$2" ]
      ;;
  esac
}

# --- userdata-type: the prefix table of type_from_starts_with() ---

@test "userdata-type maps each documented header to its content type" {
  type_of '#!/bin/sh\necho hi\n'
  [ "$output" = text/x-shellscript ]
  type_of '#cloud-config\nruncmd: []\n'
  [ "$output" = text/cloud-config ]
  type_of '#cloud-boothook\n#!/bin/sh\necho hi\n'
  [ "$output" = text/cloud-boothook ]
  type_of '## template: jinja\n#!/bin/sh\necho hi\n'
  [ "$output" = text/jinja2 ]
  type_of '#include\nhttp://example.invalid/script\n'
  [ "$output" = text/x-include-url ]
  type_of '#include-once\nhttp://example.invalid/script\n'
  [ "$output" = text/x-include-once-url ]
  type_of '#part-handler\n'
  [ "$output" = text/part-handler ]
}

@test "userdata-type tries the longest prefix first" {
  type_of '#cloud-config-archive\n- content: hi\n'
  [ "$output" = text/cloud-config-archive ]
  type_of '#cloud-config-jsonp\n{}\n'
  [ "$output" = text/cloud-config-jsonp ]
}

@test "userdata-type ignores case and leading white space but needs the header first" {
  type_of '#CLOUD-CONFIG\n'
  [ "$output" = text/cloud-config ]
  type_of '\n\n  #!/bin/sh\necho hi\n'
  [ "$output" = text/x-shellscript ]
  type_of '# a comment first\n#cloud-config\n'
  [ "$output" = unhandled ]
  type_of '# cloud-config\n'
  [ "$output" = unhandled ]
  type_of 'echo hi\n'
  [ "$output" = unhandled ]
}

@test "userdata-type matches a prefix with no word boundary" {
  type_of '#cloud-configuration\n'
  [ "$output" = text/cloud-config ]
  type_of '#includes are great\n'
  [ "$output" = text/x-include-url ]
}

@test "userdata-type sniffs MIME-Version in the first 4096 bytes only" {
  type_of 'Content-Type: multipart/mixed; boundary="x"\nMIME-Version: 1.0\n\n'
  [ "$output" = mime ]
  type_of '#!/bin/sh\n# MIME-Version: 1.0\necho hi\n'
  [ "$output" = mime ]
  head -c 5000 /dev/zero >"$BATS_TEST_TMPDIR/zeros"
  tr '\0' x <"$BATS_TEST_TMPDIR/zeros" >"$BATS_TEST_TMPDIR/filler"
  {
    printf '#!/bin/sh\n# '
    cat "$BATS_TEST_TMPDIR/filler"
    printf '\n# MIME-Version: 1.0\n'
  } >"$BATS_TEST_TMPDIR/late"
  run_lab "$LAB/userdata-type.sh" "$BATS_TEST_TMPDIR/late"
  [ "$status" -eq 0 ]
  [ "$output" = text/x-shellscript ]
}

# --- shellify: how runcmd and bootcmd items become one script ---

@test "shellify writes a #!/bin/sh header and passes a string item through for sh to interpret" {
  # shellcheck disable=SC2016 # the expansion belongs to the generated script
  printf '%s\n' 'str:echo $((1 + 2))' >"$BATS_TEST_TMPDIR/items"
  shellify_to "$BATS_TEST_TMPDIR/runcmd"
  first=$(head -n 1 "$BATS_TEST_TMPDIR/runcmd")
  second=$(sed -n 2p "$BATS_TEST_TMPDIR/runcmd")
  [ "$first" = '#!/bin/sh' ]
  # shellcheck disable=SC2016 # the expansion belongs to the generated script
  [ "$second" = 'echo $((1 + 2))' ]
  run_lab "$BATS_TEST_TMPDIR/runcmd"
  [ "$status" -eq 0 ]
  [ "$output" = 3 ]
}

@test "shellify quotes every argument of a list item so nothing is expanded or split" {
  # shellcheck disable=SC2016 # the text is meant to reach the generated script unexpanded
  printf 'list:echo\t%s\t%s\n' '$HOME; echo pwned' "it's" >"$BATS_TEST_TMPDIR/items"
  shellify_to "$BATS_TEST_TMPDIR/runcmd"
  second=$(sed -n 2p "$BATS_TEST_TMPDIR/runcmd")
  [ "$second" = "'echo' '\$HOME; echo pwned' 'it'\\''s'" ]
  run_lab "$BATS_TEST_TMPDIR/runcmd"
  [ "$status" -eq 0 ]
  [ "$output" = "\$HOME; echo pwned it's" ]
}

@test "shellify skips a null item and rejects an unknown item kind" {
  printf 'null:\nstr:echo x\n' >"$BATS_TEST_TMPDIR/items"
  shellify_to "$BATS_TEST_TMPDIR/runcmd"
  nlines=$(wc -l <"$BATS_TEST_TMPDIR/runcmd")
  [ $((nlines)) -eq 2 ]
  printf 'oops\n' >"$BATS_TEST_TMPDIR/items"
  run_lab "$LAB/shellify.sh" <"$BATS_TEST_TMPDIR/items"
  [ "$status" -eq 2 ]
  [[ $output == *"shellify: bad item: oops" ]]
}

@test "the generated script has no errexit, so its status is the status of its last item" {
  printf 'str:false\nstr:echo after\n' >"$BATS_TEST_TMPDIR/items"
  shellify_to "$BATS_TEST_TMPDIR/runcmd"
  run_lab "$BATS_TEST_TMPDIR/runcmd"
  [ "$status" -eq 0 ]
  [ "$output" = after ]
  printf 'str:echo before\nstr:false\n' >"$BATS_TEST_TMPDIR/items"
  shellify_to "$BATS_TEST_TMPDIR/runcmd"
  run_lab "$BATS_TEST_TMPDIR/runcmd"
  [ "$status" -eq 1 ]
  [ "$output" = before ]
}

# --- execve: what the kernel requires of a script that cloud-init execs directly ---

@test "execve needs #! at byte 0, although the typing step and every shell accept a leading blank line" {
  build_probe
  file=$BATS_TEST_TMPDIR/lead.sh
  printf '#!/bin/sh\necho ran\n' >"$BATS_TEST_TMPDIR/ok.sh"
  chmod +x "$BATS_TEST_TMPDIR/ok.sh"
  run "$PROBE" "$BATS_TEST_TMPDIR/ok.sh"
  [ "$status" -eq 0 ]
  [ "$output" = ran ]
  printf '\n#!/bin/sh\necho ran\n' >"$file"
  chmod +x "$file"
  type_of '\n#!/bin/sh\necho ran\n'
  [ "$output" = text/x-shellscript ]
  run "$PROBE" "$file"
  [ "$status" -eq 126 ]
  [ "$output" = "execprobe: execve $file: ENOEXEC" ]
  expect_shell_fallback "$file" ran
}

@test "execve fails with ENOEXEC for a file with no #! line, and POSIX makes the shell fall back to sh" {
  build_probe
  file=$BATS_TEST_TMPDIR/plain.sh
  printf 'echo ran\n' >"$file"
  chmod +x "$file"
  run "$PROBE" "$file"
  [ "$status" -eq 126 ]
  [ "$output" = "execprobe: execve $file: ENOEXEC" ]
  expect_shell_fallback "$file" ran
}

@test "a missing interpreter is ENOENT (status 127), and a CR after the interpreter makes it missing" {
  build_probe
  file=$BATS_TEST_TMPDIR/bad.sh
  printf '#!/nonexistent-interpreter/sh\necho ran\n' >"$file"
  chmod +x "$file"
  run "$PROBE" "$file"
  [ "$status" -eq 127 ]
  [ "$output" = "execprobe: execve $file: ENOENT" ]
  printf '#!/bin/sh\r\necho ran\r\n' >"$BATS_TEST_TMPDIR/crlf.sh"
  chmod +x "$BATS_TEST_TMPDIR/crlf.sh"
  run "$PROBE" "$BATS_TEST_TMPDIR/crlf.sh"
  [ "$status" -eq 127 ]
  [ "$output" = "execprobe: execve $BATS_TEST_TMPDIR/crlf.sh: ENOENT" ]
}

# --- dos2unix-first: the CR LF rule of cloudinit.util.dos2unix() ---

@test "dos2unix-first converts only when the first line ends in CR LF, in every awk" {
  awks=$(lab_awks)
  while IFS= read -r awkcmd; do
    printf '#!/bin/sh\r\necho hi\r\n' >"$BATS_TEST_TMPDIR/a"
    AWK=$awkcmd run_lab "$LAB/dos2unix-first.sh" "$BATS_TEST_TMPDIR/a"
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf '#!/bin/sh\necho hi')" ]
    printf '#!/bin/sh\necho hi\r\n' >"$BATS_TEST_TMPDIR/b"
    AWK=$awkcmd run_lab "$LAB/dos2unix-first.sh" "$BATS_TEST_TMPDIR/b"
    [ "$output" = "$(printf '#!/bin/sh\necho hi\r')" ]
    printf '\n#!/bin/sh\r\necho hi\r\n' >"$BATS_TEST_TMPDIR/c"
    AWK=$awkcmd run_lab "$LAB/dos2unix-first.sh" "$BATS_TEST_TMPDIR/c"
    [ "$output" = "$(printf '\n#!/bin/sh\r\necho hi\r')" ]
    printf 'a\r\nb\rc\r\n' >"$BATS_TEST_TMPDIR/d"
    AWK=$awkcmd run_lab "$LAB/dos2unix-first.sh" "$BATS_TEST_TMPDIR/d"
    [ "$output" = "$(printf 'a\nb\rc')" ]
  done <<<"$awks"
}

@test "a CRLF script cannot be exec'd until dos2unix-first converts it" {
  build_probe
  printf '#!/bin/sh\r\necho ran\r\n' >"$BATS_TEST_TMPDIR/crlf.sh"
  chmod +x "$BATS_TEST_TMPDIR/crlf.sh"
  run "$PROBE" "$BATS_TEST_TMPDIR/crlf.sh"
  [ "$status" -eq 127 ]
  run_lab "$LAB/dos2unix-first.sh" "$BATS_TEST_TMPDIR/crlf.sh"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/fixed.sh"
  chmod +x "$BATS_TEST_TMPDIR/fixed.sh"
  run "$PROBE" "$BATS_TEST_TMPDIR/fixed.sh"
  [ "$status" -eq 0 ]
  [ "$output" = ran ]
}

# --- runparts: how scripts_user runs the scripts directory ---

@test "runparts runs in name order, dot files included, continues past a failure, and reports once" {
  build_probe
  d=$BATS_TEST_TMPDIR/scripts
  mkdir "$d" "$d/40-subdir"
  printf '#!/bin/sh\necho hidden\n' >"$d/.hidden"
  printf '#!/bin/sh\necho first\n' >"$d/10-first"
  printf '#!/bin/sh\necho second\nexit 3\n' >"$d/20-fail"
  printf '#!/bin/sh\necho last\n' >"$d/30-last"
  printf 'plain data\n' >"$d/readme"
  printf '#!/bin/sh\necho runcmd-ran\n' >"$d/runcmd"
  chmod +x "$d/.hidden" "$d/10-first" "$d/20-fail" "$d/30-last" "$d/runcmd"
  run_lab "$LAB/runparts.sh" "$PROBE" "$d"
  [ "$status" -eq 1 ]
  expected="hidden
first
second
last
skipping $d/readme as its not executable or the underlying file system is mounted without executable permissions.
runcmd-ran
Runparts: 1 failures (20-fail) in 5 attempted commands"
  [ "$output" = "$expected" ]
}

@test "runparts counts a file with no #! line as a failure, though a shell would have run it" {
  build_probe
  d=$BATS_TEST_TMPDIR/scripts
  mkdir "$d"
  printf 'echo ran-without-shebang\n' >"$d/10-noshebang"
  chmod +x "$d/10-noshebang"
  run_lab "$LAB/runparts.sh" "$PROBE" "$d"
  [ "$status" -eq 1 ]
  expected="execprobe: execve $d/10-noshebang: ENOEXEC
Runparts: 1 failures (10-noshebang) in 1 attempted commands"
  [ "$output" = "$expected" ]
  expect_shell_fallback "$d/10-noshebang" ran-without-shebang
}

@test "runparts succeeds quietly when every script succeeds and skips a missing directory" {
  build_probe
  d=$BATS_TEST_TMPDIR/scripts
  mkdir "$d"
  printf '#!/bin/sh\necho ok\n' >"$d/10-ok"
  chmod +x "$d/10-ok"
  run_lab "$LAB/runparts.sh" "$PROBE" "$d"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  run_lab "$LAB/runparts.sh" "$PROBE" "$BATS_TEST_TMPDIR/does-not-exist"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- per: the semaphores of cloud-init-per ---

@test "per once runs the command a single time across invocations" {
  count=$BATS_TEST_TMPDIR/count
  for _ in 1 2 3; do
    run_lab "$LAB/per.sh" once greet "$LAB/append.sh" ran "$count"
    [ "$status" -eq 0 ]
  done
  runs=$(wc -l <"$count")
  [ $((runs)) -eq 1 ]
}

@test "per records a failed command as done and never retries it" {
  count=$BATS_TEST_TMPDIR/count
  run_lab "$LAB/per.sh" once flaky "$LAB/append.sh" attempt "$count" 3
  [ "$status" -eq 3 ]
  run_lab "$LAB/per.sh" once flaky "$LAB/append.sh" attempt "$count" 3
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  attempts=$(wc -l <"$count")
  [ $((attempts)) -eq 1 ]
  IFS= read -r line <"$PER_ONCE_DIR/bootper.flaky.once"
  [ "${line%%"$TAB"*}" = 3 ]
}

@test "per always runs every time, and an instance semaphore is per instance while once is not" {
  count=$BATS_TEST_TMPDIR/count
  for _ in 1 2 3; do
    run_lab "$LAB/per.sh" always tick "$LAB/append.sh" always "$count"
    [ "$status" -eq 0 ]
  done
  runs=$(wc -l <"$count")
  [ $((runs)) -eq 3 ]
  inst=$BATS_TEST_TMPDIR/inst-count
  once=$BATS_TEST_TMPDIR/once-count
  for _ in 1 2; do
    run_lab "$LAB/per.sh" instance setup "$LAB/append.sh" i "$inst"
    run_lab "$LAB/per.sh" once setup "$LAB/append.sh" o "$once"
  done
  # A new instance ID is a new instance semaphore directory; the once semaphore is unchanged.
  export PER_INSTANCE_DIR=$BATS_TEST_TMPDIR/instance-2/sem
  run_lab "$LAB/per.sh" instance setup "$LAB/append.sh" i "$inst"
  run_lab "$LAB/per.sh" once setup "$LAB/append.sh" o "$once"
  inst_runs=$(wc -l <"$inst")
  once_runs=$(wc -l <"$once")
  [ $((inst_runs)) -eq 2 ]
  [ $((once_runs)) -eq 1 ]
}

@test "per turns dashes in the name into underscores and rejects a slash and an unknown frequency" {
  run_lab "$LAB/per.sh" once do-hosts true
  [ "$status" -eq 0 ]
  [ -e "$PER_ONCE_DIR/bootper.do_hosts.once" ]
  [ ! -e "$PER_ONCE_DIR/bootper.do-hosts.once" ]
  run_lab "$LAB/per.sh" once a/b true
  [ "$status" -eq 1 ]
  [ "$output" = "name cannot contain a /" ]
  run_lab "$LAB/per.sh" weekly x true
  [ "$status" -eq 1 ]
  [ "$output" = "invalid frequency: weekly" ]
}

# --- sh-features: what #!/bin/sh means on the instance ---

@test "sh-features reports which bash-isms the shell under test accepts" {
  run_lab "$LAB/sh-features.sh"
  [ "$status" -eq 0 ]
  pipefail='' squote='' herestring='' dbracket='' brace=''
  eval "$output"
  case $(lab_shell_family) in
    bash | zsh | ksh93)
      [ "$pipefail $squote $herestring $dbracket $brace" = "yes yes yes yes yes" ]
      ;;
    zsh-sh)
      [ "$pipefail $squote $herestring $dbracket $brace" = "yes yes yes yes no" ]
      ;;
    dash)
      # pipefail and $'..' vary by build: Debian's dash 0.5.12-12 has pipefail (Debian patch) but
      # not $'..', Alpine's dash 0.5.12 has neither, Homebrew dash 0.5.13.5 has both (measured).
      # dash has no [[ of its own, but it runs an external command named [[ if PATH has one: Alpine's
      # BusyBox installs /usr/bin/[[ (measured), so the expected answer follows what PATH holds.
      [ "$herestring $brace" = "no no" ]
      # bats `run` returns 0 even when the command is missing, so read $status.
      run_lab_c 'command -v "[["'
      if [ "$status" -eq 0 ]; then
        [ "$dbracket" = yes ]
      else
        [ "$dbracket" = no ]
      fi
      ;;
    posh)
      [ "$squote" = no ]
      ;;
    mksh | yash | busybox)
      [ "$squote" = yes ]
      ;;
    *) false ;;
  esac
}
