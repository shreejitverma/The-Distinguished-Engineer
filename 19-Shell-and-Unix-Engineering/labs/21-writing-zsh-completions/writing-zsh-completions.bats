#!/usr/bin/env bats
# Tests for the zsh completion lab: a real interactive zsh on a pty (capture.zsh), compinit and
# compdef behavior (compinit-probe.zsh), and the cache layer (cache-probe.zsh).
# Every zsh behavior is asserted under zsh and zsh --emulate sh; every other shell must show that
# the completion system is absent.

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  # shellcheck disable=SC2034 # used by tests
  WORK="$BATS_TEST_TMPDIR"
}

# other_shell_has_no_compsys: assert the zsh completion machinery is missing from the shell under test.
other_shell_has_no_compsys() {
  # shellcheck disable=SC2016 # the loop belongs to the shell under test
  run_lab_c 'for c in compdef compinit compaudit zstyle zmodload compadd compset; do
    if command -v "$c" >/dev/null 2>&1; then echo "present:$c"; fi
  done; echo done'
  [ "$status" -eq 0 ]
  [ "$output" = "done" ]
}

# zsh_capture LINE...: run capture.zsh under the shell under test.
zsh_capture() {
  if [ "$1" = -z ]; then
    local zcode=$2
    shift 2
    run_lab "$LAB/capture.zsh" -z "$zcode" "$WORK/cap" "$LAB" "$@"
  else
    run_lab "$LAB/capture.zsh" "$WORK/cap" "$LAB" "$@"
  fi
}

CTX_ROOT=':complete:labtool'

@test "TAB after the command name offers exactly its three subcommands" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture 'labtool '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool 
MATCH $CTX_ROOT:argument-1 build
MATCH $CTX_ROOT:argument-1 deploy
MATCH $CTX_ROOT:argument-1 status" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "a typed prefix filters the subcommands and a non-matching word offers nothing" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture 'labtool de' 'labtool nope'
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool de
MATCH $CTX_ROOT:argument-1 deploy
CASE labtool nope" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "rewriting curcontext in the args state puts the subcommand in the command field" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture 'labtool deploy '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool deploy 
MATCH :complete:labtool-deploy:argument-1 dev
MATCH :complete:labtool-deploy:argument-1 prod
MATCH :complete:labtool-deploy:argument-1 stage" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "options are offered only after a dash, and an exclusion list hides --verbose once -v is typed" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture 'labtool -' 'labtool -v --ver' 'labtool --version '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool -
MATCH $CTX_ROOT:options --config
MATCH $CTX_ROOT:options --set
MATCH $CTX_ROOT:options --verbose
MATCH $CTX_ROOT:options --version
MATCH $CTX_ROOT:options -v
CASE labtool -v --ver
MATCH $CTX_ROOT:options --version
CASE labtool --version " ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "an option argument gets an option-NAME-N context and its own value list" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture 'labtool build -j '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool build -j 
MATCH :complete:labtool-build:option-j-1 1
MATCH :complete:labtool-build:option-j-1 2
MATCH :complete:labtool-build:option-j-1 4
MATCH :complete:labtool-build:option-j-1 8" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "_files -g keeps matching files and directories and drops the rest" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture 'labtool build '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool build 
MATCH :complete:labtool-build:argument-rest a.c
MATCH :complete:labtool-build:argument-rest sub" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "_wanted offers a plain tag list with an empty argument field" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture 'labtool status '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool status 
MATCH :complete:labtool-status: json
MATCH :complete:labtool-status: text" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "compset -P moves KEY= into IPREFIX so keys and then values are completed" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture 'labtool --set=' 'labtool --set=color='
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool --set=
MATCH $CTX_ROOT:option--set-1 color
MATCH $CTX_ROOT:option--set-1 level
CASE labtool --set=color=
MATCH $CTX_ROOT:option--set-1 off
MATCH $CTX_ROOT:option--set-1 on" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "tag-order with a lone hyphen switches off every tag in one context and leaves the others alone" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture -z "zstyle ':completion:*:*:labtool-deploy:*:*' tag-order -" 'labtool deploy ' 'labtool '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool deploy 
CASE labtool 
MATCH $CTX_ROOT:argument-1 build
MATCH $CTX_ROOT:argument-1 deploy
MATCH $CTX_ROOT:argument-1 status" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "ignored-patterns scoped to the targets tag drops stage and leaves other contexts alone" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      zsh_capture -z "zstyle ':completion:*:*:labtool-deploy:*:targets' ignored-patterns 'st*'" 'labtool deploy ' 'labtool build '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE labtool deploy 
MATCH :complete:labtool-deploy:argument-1 dev
MATCH :complete:labtool-deploy:argument-1 prod
CASE labtool build 
MATCH :complete:labtool-build:argument-rest a.c
MATCH :complete:labtool-build:argument-rest sub" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

# --- compinit, the dump file, and compdef ---------------------------------------------------

# header_count TEXT: the file count from the HEADER line of TEXT.
header_count() {
  printf "%s\n" "$1" | sed -n 's/^HEADER #files: \([0-9]*\) version: .*/\1/p'
}

@test "compinit writes a dump whose header counts fpath files and a new file regenerates it" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      run_lab "$LAB/compinit-probe.zsh" seed "$WORK/ci"
      [ "$status" -eq 0 ]
      run_lab "$LAB/compinit-probe.zsh" run "$WORK/ci"
      [ "$status" -eq 0 ]
      before=$(header_count "$output")
      [ -n "$before" ]
      case $output in *"COMP labone _labone"*"COMP labtwo _labtwo"*"COMP labthree none"*) ;; *) false ;; esac
      run_lab "$LAB/compinit-probe.zsh" add "$WORK/ci"
      run_lab "$LAB/compinit-probe.zsh" run "$WORK/ci" -w
      [ "$status" -eq 0 ]
      after=$(header_count "$output")
      [ "$after" -eq $((before + 1)) ]
      case $output in *"number of files in dump $before differ from files found in \$fpath $((before + 1))"*) ;; *) false ;; esac
      case $output in *"COMP labthree _labthree"*) ;; *) false ;; esac
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "compinit -C trusts the dump: a new function file stays invisible and the header is unchanged" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      run_lab "$LAB/compinit-probe.zsh" seed "$WORK/ci"
      run_lab "$LAB/compinit-probe.zsh" run "$WORK/ci"
      before=$(header_count "$output")
      run_lab "$LAB/compinit-probe.zsh" add "$WORK/ci"
      run_lab "$LAB/compinit-probe.zsh" run "$WORK/ci" -C
      [ "$status" -eq 0 ]
      after=$(header_count "$output")
      [ "$after" -eq "$before" ]
      case $output in *"COMP labthree none"*) ;; *) false ;; esac
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "editing a #compdef line without changing the file count leaves the dump stale until it is deleted" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      run_lab "$LAB/compinit-probe.zsh" seed "$WORK/ci"
      run_lab "$LAB/compinit-probe.zsh" run "$WORK/ci"
      run_lab "$LAB/compinit-probe.zsh" retarget "$WORK/ci"
      run_lab "$LAB/compinit-probe.zsh" run "$WORK/ci"
      [ "$status" -eq 0 ]
      case $output in *"COMP labone _labone"*"COMP labone-renamed none"*) ;; *) false ;; esac
      rm -f "$WORK/ci/dump"
      run_lab "$LAB/compinit-probe.zsh" run "$WORK/ci"
      [ "$status" -eq 0 ]
      case $output in *"COMP labone none"*"COMP labone-renamed _labone"*) ;; *) false ;; esac
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "compdef: -n keeps an existing binding, cmd=service shares one, a string is eval'd, -d deletes" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      run_lab "$LAB/compinit-probe.zsh" seed "$WORK/ci"
      run_lab "$LAB/compinit-probe.zsh" defs "$WORK/ci"
      [ "$status" -eq 0 ]
      [ "$output" = 'plain _gnu_generic
no-overwrite _gnu_generic
service _gnu_generic via foo
eval-string _files -g "*.h"
deleted none' ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "compaudit flags a world-writable fpath directory even when you own it, and passes a 0755 one" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      run_lab "$LAB/compinit-probe.zsh" seed "$WORK/ci"
      chmod 755 "$WORK/ci/fn"
      run_lab "$LAB/compinit-probe.zsh" audit "$WORK/ci"
      [ "$status" -eq 0 ]
      [ "$output" = 'AUDIT clean' ]
      chmod 777 "$WORK/ci/fn"
      run_lab "$LAB/compinit-probe.zsh" audit "$WORK/ci"
      [ "$status" -eq 0 ]
      real=$(cd "$WORK/ci/fn" && pwd -P)
      [ "$output" = "AUDIT insecure: There are insecure directories:
$real" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

# --- the cache layer ------------------------------------------------------------------------

@test "a cache without a cache-policy never expires, and a policy function makes an old one invalid" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      run_lab "$LAB/cache-probe.zsh" policy "$WORK/k"
      [ "$status" -eq 0 ]
      [ "$output" = 'no-policy: valid
with-policy: invalid' ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "_retrieve_cache sources the cache file, so a cache file is code" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      run_lab "$LAB/cache-probe.zsh" exec "$WORK/k"
      [ "$status" -eq 0 ]
      [ "$output" = 'cache file executed' ]
      [ -e "$WORK/k/ran" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "_store_cache creates the cache directory with mode 0700 and the array round-trips" {
  case $(lab_shell_family) in
    zsh | zsh-sh)
      run_lab "$LAB/cache-probe.zsh" mode "$WORK/k"
      [ "$status" -eq 0 ]
      [ "$output" = 'cache dir mode 8#700' ]
      run_lab "$LAB/cache-probe.zsh" roundtrip "$WORK/k2"
      [ "$status" -eq 0 ]
      [ "$output" = 'retrieved 3 elements: alpha|beta gamma|delta' ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

# --- portability of the surrounding syntax ----------------------------------------------------

@test "autoload exists as a command in ksh93 and mksh (function autoloading) but not in the POSIX-only shells" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'if command -v autoload >/dev/null 2>&1; then echo present; else echo absent; fi'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | zsh-sh | ksh93 | mksh) [ "$output" = present ] ;;
    bash | dash | busybox | yash | posh) [ "$output" = absent ] ;;
    *) false ;;
  esac
}

@test "native zsh reads 0777 as decimal in arithmetic, so a mode mask needs 8#777" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'echo $((0777 + 0))'
  case $(lab_shell_family) in
    # mksh R59 and ksh93u+m 1.0.10 read a leading 0 as octal only under set -o posix (measured in the
    # Debian image); macOS ksh93u+ 2012 reads it as octal by default.
    zsh | mksh) [ "$status" -eq 0 ] && [ "$output" = 777 ] ;;
    zsh-sh | bash | dash | busybox | posh | yash) [ "$status" -eq 0 ] && [ "$output" = 511 ] ;;
    ksh93)
      case $(lab_shell_version) in
        *93u+m*) [ "$status" -eq 0 ] && [ "$output" = 777 ] ;;
        *) [ "$status" -eq 0 ] && [ "$output" = 511 ] ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "zsh --emulate sh has no fpath array and no zstyle until zsh/zutil is loaded, but keeps FPATH as a string" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'n=${#fpath}; if command -v zstyle >/dev/null 2>&1; then z=zstyle; else z=none; fi
    if [ -n "${FPATH-}" ]; then f=set; else f=empty; fi; echo "$n $z $f"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh)
      # shellcheck disable=SC2086,SC2248 # split the three words on purpose
      set -- $output
      [ "$1" -gt 0 ] && [ "$2" = zstyle ] && [ "$3" = set ]
      ;;
    zsh-sh) [ "$output" = "0 none set" ] ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}

@test "a bare compadd ignores the ignored-patterns style, while _wanted with a tag honors it" {
  style="zstyle ':completion:*:commands' ignored-patterns 'b*'"
  case $(lab_shell_family) in
    zsh | zsh-sh)
      run_lab "$LAB/capture.zsh" -z "$style" "$WORK/bad" "$LAB/variants/buggy" 'mytool '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE mytool 
MATCH :complete:mytool: build
MATCH :complete:mytool: test" ]
      run_lab "$LAB/capture.zsh" -z "$style" "$WORK/good" "$LAB/variants/fixed" 'mytool '
      [ "$status" -eq 0 ]
      [ "$output" = "CASE mytool 
MATCH :complete:mytool:argument-1 test" ]
      ;;
    bash | dash | busybox | yash | posh | mksh | ksh93) other_shell_has_no_compsys ;;
    *) false ;;
  esac
}
