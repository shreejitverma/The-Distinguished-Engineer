#!/usr/bin/env bats
# Tests for the Debian maintainer-script lab: the toy package scripts, the model of dpkg's call
# sequence (fakedpkg.sh), the conffile decision model, the rm_conffile model, and the set -e rules
# that decide whether a failing script stops dpkg.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  FAKEDPKG=$LAB/fakedpkg.sh
  SCRIPTS=$LAB/hello-scripts
  CONFDEC=$LAB/conffile-decision.sh
  RMCONF=$LAB/rm-conffile.sh
  ROOT=$BATS_TEST_TMPDIR/root
  STATE=$ROOT/var/lib/fakedpkg
  mkdir -p "$ROOT"
  # The model runs every maintainer script under the shell under test.
  export FAKEDPKG_SHELL="${LAB_SHELL:-sh}"
  unset FAKEDPKG_FAIL
}

# mkpkg DIR VERSION: a package directory holding the toy scripts and one version-specific file.
mkpkg() {
  mkdir -p "$1/files/usr/share/hello"
  printf '%s\n' "$2" >"$1/version"
  cp "$SCRIPTS"/preinst "$SCRIPTS"/postinst "$SCRIPTS"/prerm "$SCRIPTS"/postrm "$1/"
  printf 'payload %s\n' "$2" >"$1/files/usr/share/hello/only-$2"
}

# fd ARG...: run the dpkg model against $ROOT through the shell under test.
fd() {
  run_lab "$FAKEDPKG" "$ROOT" "$@"
}

# trace: the recorded script calls, one per line.
trace() {
  cat "$STATE/trace"
}

pkgstatus() {
  cat "$STATE/status"
}

# install_v1_then_clear: install version 1.0, build version 2.0, then forget the install trace.
install_v1_then_clear() {
  mkpkg "$BATS_TEST_TMPDIR/v1" 1.0
  mkpkg "$BATS_TEST_TMPDIR/v2" 2.0
  fd install "$BATS_TEST_TMPDIR/v1"
  [ "$status" -eq 0 ]
  : >"$STATE/trace"
}

# --- the call sequence (Debian Policy 6.5 - 6.8) -------------------------------------------

@test "a fresh install runs preinst install, then postinst configure with an EMPTY second argument" {
  mkpkg "$BATS_TEST_TMPDIR/v1" 1.0
  fd install "$BATS_TEST_TMPDIR/v1"
  [ "$status" -eq 0 ]
  want="new-preinst install
postinst configure ''"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = installed ]
  # The empty argument is a real argument: $# is 2, not 1 (the toy postinst records it).
  actual=$(cat "$ROOT/var/lib/hello/argc")
  [ "$actual" = 2 ]
  actual=$(cat "$ROOT/var/lib/hello/last-configure")
  [ "$actual" = fresh ]
}

@test "an upgrade runs old-prerm, new-preinst, old-postrm, then postinst configure OLDVERSION" {
  install_v1_then_clear
  fd install "$BATS_TEST_TMPDIR/v2"
  [ "$status" -eq 0 ]
  want="old-prerm upgrade 2.0
new-preinst upgrade 1.0 2.0
old-postrm upgrade 2.0
postinst configure 1.0"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
  actual=$(cat "$ROOT/var/lib/hello/last-configure")
  [ "$actual" = "upgraded-from 1.0" ]
  # Files only in the old version are removed after the point of no return; new ones are in place.
  [ ! -e "$ROOT/usr/share/hello/only-1.0" ]
  [ -f "$ROOT/usr/share/hello/only-2.0" ]
}

@test "unpack and configure are separate steps: after unpack the package is unpacked, not installed" {
  mkpkg "$BATS_TEST_TMPDIR/v1" 1.0
  fd unpack "$BATS_TEST_TMPDIR/v1"
  [ "$status" -eq 0 ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = unpacked ]
  actual_trace=$(trace)
  [ "$actual_trace" = "new-preinst install" ]
  [ ! -e "$ROOT/etc/hello.conf" ]
  fd configure
  [ "$status" -eq 0 ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = installed ]
  [ -f "$ROOT/etc/hello.conf" ]
}

@test "when old prerm upgrade fails, new prerm failed-upgrade can rescue the upgrade" {
  install_v1_then_clear
  FAKEDPKG_FAIL="old-prerm:upgrade" fd install "$BATS_TEST_TMPDIR/v2"
  [ "$status" -eq 0 ]
  want="old-prerm upgrade 2.0
new-prerm failed-upgrade 1.0 2.0
new-preinst upgrade 1.0 2.0
old-postrm upgrade 2.0
postinst configure 1.0"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = installed ]
}

@test "when prerm upgrade and prerm failed-upgrade both fail, old postinst abort-upgrade unwinds" {
  install_v1_then_clear
  FAKEDPKG_FAIL="old-prerm:upgrade new-prerm:failed-upgrade" fd install "$BATS_TEST_TMPDIR/v2"
  [ "$status" -ne 0 ]
  want="old-prerm upgrade 2.0
new-prerm failed-upgrade 1.0 2.0
old-postinst abort-upgrade 2.0"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = installed ]
  actual=$(cat "$STATE/version")
  [ "$actual" = 1.0 ]
}

@test "a failing new preinst upgrade unwinds with new postrm abort-upgrade then old postinst abort-upgrade, before any file is unpacked" {
  install_v1_then_clear
  FAKEDPKG_FAIL="new-preinst:upgrade" fd install "$BATS_TEST_TMPDIR/v2"
  [ "$status" -ne 0 ]
  want="old-prerm upgrade 2.0
new-preinst upgrade 1.0 2.0
new-postrm abort-upgrade 1.0 2.0
old-postinst abort-upgrade 2.0"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = installed ]
  [ ! -e "$ROOT/usr/share/hello/only-2.0" ]
  [ -f "$ROOT/usr/share/hello/only-1.0" ]
}

@test "when old postrm upgrade fails, new postrm failed-upgrade is tried and the upgrade continues" {
  install_v1_then_clear
  FAKEDPKG_FAIL="old-postrm:upgrade" fd install "$BATS_TEST_TMPDIR/v2"
  [ "$status" -eq 0 ]
  want="old-prerm upgrade 2.0
new-preinst upgrade 1.0 2.0
old-postrm upgrade 2.0
new-postrm failed-upgrade 1.0 2.0
postinst configure 1.0"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
}

@test "a failing postinst configure is not unwound: the package stays half-configured" {
  mkpkg "$BATS_TEST_TMPDIR/v1" 1.0
  FAKEDPKG_FAIL="postinst:configure" fd install "$BATS_TEST_TMPDIR/v1"
  [ "$status" -ne 0 ]
  want="new-preinst install
postinst configure ''"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = half-configured ]
}

@test "a failing preinst install unwinds with postrm abort-install and leaves the package not installed" {
  mkpkg "$BATS_TEST_TMPDIR/v1" 1.0
  FAKEDPKG_FAIL="new-preinst:install" fd install "$BATS_TEST_TMPDIR/v1"
  [ "$status" -ne 0 ]
  want="new-preinst install
new-postrm abort-install"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
  [ ! -e "$ROOT/usr/share/hello/only-1.0" ]
  [ ! -e "$STATE/status" ]
}

@test "remove keeps the script-made config file, purge deletes it" {
  install_v1_then_clear
  fd remove
  [ "$status" -eq 0 ]
  want="prerm remove
postrm remove"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = config-files ]
  [ -f "$ROOT/etc/hello.conf" ]
  [ ! -e "$ROOT/run/hello.pid" ]
  [ ! -e "$ROOT/usr/share/hello/only-1.0" ]
  : >"$STATE/trace"
  fd purge
  [ "$status" -eq 0 ]
  actual_trace=$(trace)
  [ "$actual_trace" = "postrm purge" ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = not-installed ]
  [ ! -e "$ROOT/etc/hello.conf" ]
}

@test "a failing prerm remove is unwound with postinst abort-remove and the package stays installed" {
  install_v1_then_clear
  FAKEDPKG_FAIL="prerm:remove" fd remove
  [ "$status" -ne 0 ]
  want="prerm remove
postinst abort-remove"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
  actual_status=$(pkgstatus)
  [ "$actual_status" = installed ]
  [ -f "$ROOT/usr/share/hello/only-1.0" ]
}

@test "reinstalling after remove (config-files state) passes the old and new versions to preinst install" {
  install_v1_then_clear
  fd remove
  [ "$status" -eq 0 ]
  : >"$STATE/trace"
  fd install "$BATS_TEST_TMPDIR/v2"
  [ "$status" -eq 0 ]
  want="new-preinst install 1.0 2.0
postinst configure 1.0"
  actual_trace=$(trace)
  [ "$actual_trace" = "$want" ]
}

# --- the toy package's own scripts ------------------------------------------------------------

@test "every maintainer script rejects an unknown first argument with status 1" {
  for s in preinst postinst prerm postrm; do
    run_lab "$SCRIPTS/$s" no-such-action
    [ "$status" -eq 1 ]
    case $output in
      *"$s called with unknown argument 'no-such-action'"*) ;;
      *) false ;;
    esac
  done
}

@test "postinst configure is idempotent: a second run changes nothing" {
  DPKG_ROOT=$ROOT run_lab "$SCRIPTS/postinst" configure ''
  [ "$status" -eq 0 ]
  cp -R "$ROOT" "$BATS_TEST_TMPDIR/after-first"
  DPKG_ROOT=$ROOT run_lab "$SCRIPTS/postinst" configure ''
  [ "$status" -eq 0 ]
  [ -f "$ROOT/etc/hello.conf" ]
  diff -r "$BATS_TEST_TMPDIR/after-first" "$ROOT"
}

@test "postinst configure never overwrites an administrator's edit of the config file" {
  DPKG_ROOT=$ROOT run_lab "$SCRIPTS/postinst" configure ''
  [ "$status" -eq 0 ]
  printf '%s\n' 'greeting = admin-edit' >"$ROOT/etc/hello.conf"
  DPKG_ROOT=$ROOT run_lab "$SCRIPTS/postinst" configure 1.0
  [ "$status" -eq 0 ]
  actual=$(cat "$ROOT/etc/hello.conf")
  [ "$actual" = 'greeting = admin-edit' ]
  actual=$(cat "$ROOT/var/lib/hello/last-configure")
  [ "$actual" = "upgraded-from 1.0" ]
}

@test "postrm purge twice succeeds: a purge that was interrupted can be repeated" {
  DPKG_ROOT=$ROOT run_lab "$SCRIPTS/postinst" configure ''
  [ "$status" -eq 0 ]
  [ -f "$ROOT/etc/hello.conf" ]
  DPKG_ROOT=$ROOT run_lab "$SCRIPTS/postrm" purge
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT/etc/hello.conf" ]
  DPKG_ROOT=$ROOT run_lab "$SCRIPTS/postrm" purge
  [ "$status" -eq 0 ]
}

@test "set -e makes a failed mkdir stop postinst with a nonzero status instead of reaching exit 0" {
  : >"$BATS_TEST_TMPDIR/afile"
  DPKG_ROOT=$BATS_TEST_TMPDIR/afile run_lab "$SCRIPTS/postinst" configure ''
  [ "$status" -ne 0 ]
}

# --- set -e rules (POSIX.1-2024 XCU 2.8.1 and the set utility, option -e) ----------------------

@test "set -e is ignored inside a function called from an if condition" {
  run_lab_c 'set -e; f() { false; echo after; }; if f; then echo yes; fi'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'after\nyes')" ]
}

@test "set -e ignores a failure that is not the last command of an AND-OR list, and stops on the last, except in posh" {
  run_lab_c 'set -e; false && true; echo reached'
  [ "$status" -eq 0 ]
  [ "$output" = reached ]
  run_lab_c 'set -e; true && false; echo reached'
  case $(lab_shell_family) in
    posh)
      # posh 0.14.1 does not exit when the last command of an AND-OR list fails, although POSIX
      # exempts only the commands before the last && or || (measured in the Debian matrix image).
      [ "$status" -eq 0 ]
      [ "$output" = reached ]
      ;;
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93 | dash)
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      ;;
    *) false ;;
  esac
}

@test "set -e ignores a failing non-last pipeline stage and a failure inside command substitution in an argument" {
  # shellcheck disable=SC2016 # the expansion is part of the set -e probe under the shell under test
  run_lab_c 'set -e; false | true; echo one; : $(false); echo two'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'one\ntwo')" ]
}

@test "set -e stops on an assignment whose command substitution failed" {
  # shellcheck disable=SC2016 # the expansion is part of the set -e probe under the shell under test
  run_lab_c 'set -e; x=$(false); echo reached'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "export VAR=\$(failing) hides the failure from set -e" {
  # shellcheck disable=SC2016 # the expansion is part of the set -e probe under the shell under test
  run_lab_c 'set -e; export v=$(false); echo masked'
  [ "$status" -eq 0 ]
  [ "$output" = masked ]
}

@test "the debhelper idiom 'cmd || true' keeps a postinst going, and without it the script dies with the command's status" {
  run_lab_c 'set -e; deb_invoke() { return 3; }; deb_invoke start >/dev/null || true; echo reached'
  [ "$status" -eq 0 ]
  [ "$output" = reached ]
  run_lab_c 'set -e; deb_invoke() { return 3; }; deb_invoke start >/dev/null; echo reached'
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "a debhelper-style snippet chooses start or restart from whether \$2 is empty" {
  # shellcheck disable=SC2016 # the expansion is part of the set -e probe under the shell under test
  code='set -e
    act() { printf "%s\n" "$1" >"$OUT"; }
    if [ "$1" = configure ]; then
      if [ -n "$2" ]; then _dh_action=restart; else _dh_action=start; fi
      act $_dh_action || true
    fi'
  export OUT=$BATS_TEST_TMPDIR/action
  run_lab_c "$code" postinst configure ''
  [ "$status" -eq 0 ]
  actual=$(cat "$OUT")
  [ "$actual" = start ]
  run_lab_c "$code" postinst configure 1.0
  [ "$status" -eq 0 ]
  actual=$(cat "$OUT")
  [ "$actual" = restart ]
}

@test "sourcing a missing file is a special built-in error: a non-interactive POSIX shell exits" {
  # POSIX.1-2024 XCU 2.8.1: a special built-in utility error makes a non-interactive shell exit.
  # bash outside POSIX mode and native zsh keep going; every other family exits.
  code='. /nonexistent-file-for-the-lab 2>/dev/null; echo reached'
  case $(lab_shell_family) in
    bash)
      run_lab_c '[ -o posix ]'
      if [ "$status" -eq 0 ]; then
        run_lab_c "$code"
        [ "$status" -ne 0 ]
        [ -z "$output" ]
      else
        run_lab_c "$code"
        [ "$output" = reached ]
      fi
      run_lab_c "set -o posix; $code"
      [ "$status" -ne 0 ]
      [ -z "$output" ]
      ;;
    zsh)
      run_lab_c "$code"
      [ "$output" = reached ]
      ;;
    zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      run_lab_c "$code"
      [ "$status" -ne 0 ]
      [ -z "$output" ]
      ;;
    *) false ;;
  esac
}

# --- conffile decision (dpkg src/main/configure.c) ----------------------------------------------

@test "conffile: the 2x2 table of user-edited and distributor-edited decides the default" {
  run_lab "$CONFDEC" A A A
  [ "$output" = identical ]
  run_lab "$CONFDEC" A A B
  [ "$output" = install ]
  run_lab "$CONFDEC" A C A
  [ "$output" = keep ]
  run_lab "$CONFDEC" A C B
  [ "$output" = prompt-keep ]
}

@test "conffile: a file that already equals the new one is identical, even if both differ from the old" {
  run_lab "$CONFDEC" A C C
  [ "$output" = identical ]
}

@test "conffile: a locally deleted conffile stays deleted unless the distributor changed it too" {
  run_lab "$CONFDEC" A nonexistent A
  [ "$output" = keep ]
  run_lab "$CONFDEC" A nonexistent B
  [ "$output" = prompt-keep ]
  run_lab "$CONFDEC" --confmiss A nonexistent A
  [ "$output" = new-conffile ]
}

@test "conffile: a conffile new to dpkg installs if absent and prompts if a local file exists" {
  run_lab "$CONFDEC" newconffile nonexistent B
  [ "$output" = new-conffile ]
  run_lab "$CONFDEC" newconffile C B
  [ "$output" = prompt-keep ]
}

@test "conffile: --force-confnew and --force-confold only decide a prompt, and each leaves a backup" {
  run_lab "$CONFDEC" --confnew A C B
  [ "$output" = install+dpkg-old ]
  run_lab "$CONFDEC" --confold A C B
  [ "$output" = keep+dpkg-dist ]
  # No prompt in this cell: the user did not edit the file, so --confold does not stop the update.
  run_lab "$CONFDEC" --confold A A B
  [ "$output" = install ]
}

@test "conffile: --force-confdef takes the default action and beats --force-confnew" {
  run_lab "$CONFDEC" --confdef A C B
  [ "$output" = keep+dpkg-dist ]
  run_lab "$CONFDEC" --confdef --confnew A C B
  [ "$output" = keep+dpkg-dist ]
}

@test "conffile: --force-confask prompts even for a user edit the distributor did not touch" {
  run_lab "$CONFDEC" --confask A C A
  [ "$output" = prompt-keep ]
}

# --- rm_conffile model (dpkg-maintscript-helper) ----------------------------------------------

mk_obsolete() {
  mkdir -p "$ROOT/etc"
  printf '%s\n' 'old setting' >"$ROOT/etc/obsolete.conf"
  ORIG_SUM=$(cksum <"$ROOT/etc/obsolete.conf")
  export ORIG_SUM
}

@test "rm_conffile: an unmodified obsolete conffile is moved aside in preinst and deleted in postinst" {
  mk_obsolete
  DPKG_ROOT=$ROOT DPKG_MAINTSCRIPT_NAME=preinst run_lab "$RMCONF" /etc/obsolete.conf 2 -- upgrade 1
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT/etc/obsolete.conf" ]
  [ -e "$ROOT/etc/obsolete.conf.dpkg-remove" ]
  DPKG_ROOT=$ROOT DPKG_MAINTSCRIPT_NAME=postinst run_lab "$RMCONF" /etc/obsolete.conf 2 -- configure 1
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT/etc/obsolete.conf.dpkg-remove" ]
  [ ! -e "$ROOT/etc/obsolete.conf" ]
}

@test "rm_conffile: a locally modified obsolete conffile is kept as .dpkg-bak" {
  mk_obsolete
  printf '%s\n' 'admin edit' >"$ROOT/etc/obsolete.conf"
  DPKG_ROOT=$ROOT DPKG_MAINTSCRIPT_NAME=preinst run_lab "$RMCONF" /etc/obsolete.conf 2 -- upgrade 1
  [ "$status" -eq 0 ]
  [ -e "$ROOT/etc/obsolete.conf.dpkg-backup" ]
  DPKG_ROOT=$ROOT DPKG_MAINTSCRIPT_NAME=postinst run_lab "$RMCONF" /etc/obsolete.conf 2 -- configure 1
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT/etc/obsolete.conf" ]
  actual=$(cat "$ROOT/etc/obsolete.conf.dpkg-bak")
  [ "$actual" = 'admin edit' ]
}

@test "rm_conffile: postrm abort-upgrade puts the moved-away file back" {
  mk_obsolete
  DPKG_ROOT=$ROOT DPKG_MAINTSCRIPT_NAME=preinst run_lab "$RMCONF" /etc/obsolete.conf 2 -- upgrade 1
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT/etc/obsolete.conf" ]
  DPKG_ROOT=$ROOT DPKG_MAINTSCRIPT_NAME=postrm run_lab "$RMCONF" /etc/obsolete.conf 2 -- abort-upgrade 1
  [ "$status" -eq 0 ]
  actual=$(cat "$ROOT/etc/obsolete.conf")
  [ "$actual" = 'old setting' ]
}

@test "rm_conffile: an upgrade from a version newer than LASTVERSION leaves the file alone" {
  mk_obsolete
  DPKG_ROOT=$ROOT DPKG_MAINTSCRIPT_NAME=preinst run_lab "$RMCONF" /etc/obsolete.conf 2 -- upgrade 3
  [ "$status" -eq 0 ]
  actual=$(cat "$ROOT/etc/obsolete.conf")
  [ "$actual" = 'old setting' ]
}

# --- portable output (Debian Policy 10.4 requires echo -n only "if implemented as a built-in") ---

@test "printf '%s' prints backslashes verbatim and adds no newline in every shell" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'printf "%s" "a\tb"'
  [ "$status" -eq 0 ]
  [ "$output" = 'a\tb' ]
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'printf "%s" x | od -c | head -n 1 | tr -s " "'
  [ "$status" -eq 0 ]
  # od -c shows a trailing newline as the two characters \n; it must be absent.
  case $output in
    *'\n'*) false ;;
    "0000000 x"*) ;;
    *) false ;;
  esac
}

@test "a script ending in a failed AND-OR list exits 1 even though set -e ignored it, and an explicit exit 0 fixes that" {
  run_lab_c 'set -e; [ -f /nonexistent-file-for-the-lab ] && echo present'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run_lab_c 'set -e; [ -f /nonexistent-file-for-the-lab ] && echo present; exit 0'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
