#!/bin/sh
# make_probe.sh: write a tiny Makefile for one recipe-execution mechanism, run the make under test on it, and print what happened.
# Usage: make_probe.sh MODE DIR [RECIPE_SHELL [VARIANT]]
#   MODE: lines env prefixes dryrun errexit shellflags shellvar fastpath eager bsnl echo
#         sigterm deleteonerror argmax
#   DIR: an existing empty scratch directory; every file is created there and nothing is removed.
#   RECIPE_SHELL: value passed as SHELL=... on the make command line; empty keeps make's default /bin/sh.
#   VARIANT: selects one case inside the modes errexit, shellvar, fastpath, sigterm, deleteonerror, argmax.
# LAB_MAKE names the make to run (default: make); the lab needs GNU make 3.81 or newer.
# Example: make_probe.sh lines /tmp/w  ->  cwd-after-cd-line=w, x-after-assignment-line=[], ...

mode=${1:?usage: make_probe.sh MODE DIR [RECIPE_SHELL [VARIANT]]}
dir=${2:?usage: make_probe.sh MODE DIR [RECIPE_SHELL [VARIANT]]}
recipe_shell=${3-}
variant=${4-}
make=${LAB_MAKE:-make}
here=$(cd "$(dirname "$0")" && pwd) || exit 1
cd "$dir" || exit 1

# A make that started the suite must not leak jobserver, flags, or level state into the probe.
unset MAKEFLAGS MAKELEVEL MFLAGS GNUMAKEFLAGS MAKEFILES

# mkfile NAME: write stdin to NAME, turning a leading run of four spaces into the tab a recipe line needs.
mkfile() {
  awk '/^    / { sub(/^    /, "\t") } { print }' >"$1"
}

# run_make ARGS...: run make with the recipe shell (if any), merge stderr into stdout, then report make's own status.
run_make() {
  if [ -n "$recipe_shell" ]; then
    "$make" "SHELL=$recipe_shell" "$@" 2>&1
  else
    "$make" "$@" 2>&1
  fi
  printf 'status=%s\n' "$?"
}

# presence NAME: print "present" or "absent" for a file, computed from the file system.
presence() {
  if [ -e "$1" ]; then
    printf 'present\n'
  else
    printf 'absent\n'
  fi
}

bad_variant() {
  printf 'error: unknown variant for %s: %s\n' "$mode" "$variant" >&2
  exit 2
}

case $mode in
  lines)
    mkdir sub
    mkfile Makefile <<'EOF'
all:
    @cd sub
    @echo "cwd-after-cd-line=$$(basename "$$(pwd)")"
    @x=1
    @echo "x-after-assignment-line=[$$x]"
    @cd sub && echo "joined-line-cwd=$$(basename "$$(pwd)")"
    @echo $$$$ >>pids
    @echo $$$$ >>pids
    @n=$$(sort -u pids | wc -l | tr -d ' '); echo "distinct-shell-pids=$$n"
EOF
    run_make
    ;;
  env)
    mkfile Makefile <<'EOF'
export EXPORTED = from-makefile
PLAIN = from-makefile
all:
    @echo "plain make=$(PLAIN) shell=[$$PLAIN]"
    @echo "exported make=$(EXPORTED) shell=[$$EXPORTED]"
    @echo "cmdline make=$(CMDVAR) shell=[$$CMDVAR]"
    @echo "makelevel=[$$MAKELEVEL]"
    @$(MAKE) -s -f Makefile sub
sub:
    @echo "sub-make makelevel=[$$MAKELEVEL] cmdvar=[$$CMDVAR]"
EOF
    run_make -s CMDVAR=from-command-line
    ;;
  prefixes | dryrun)
    mkfile Makefile <<'EOF'
all:
    echo plain
    @echo silent
    -false
    +echo plus
    echo $(MAKE) > marker
EOF
    if [ "$mode" = dryrun ]; then
      run_make -n
    else
      run_make
    fi
    state=$(presence marker)
    printf 'marker=%s\n' "$state"
    ;;
  errexit)
    case $variant in
      plain)
        mkfile Makefile <<'EOF'
all:
    @false; echo reached
flags:
    @echo "shellflags=[$(.SHELLFLAGS)]"
EOF
        ;;
      posix)
        mkfile Makefile <<'EOF'
.POSIX:
all:
    @false; echo reached
flags:
    @echo "shellflags=[$(.SHELLFLAGS)]"
EOF
        ;;
      ignore)
        mkfile Makefile <<'EOF'
.POSIX:
all:
    @-false; echo reached
flags:
    @echo "shellflags=[$(.SHELLFLAGS)]"
EOF
        ;;
      *) bad_variant ;;
    esac
    run_make all
    run_make flags
    ;;
  shellflags)
    mkfile Makefile <<'EOF'
.SHELLFLAGS = -u -c
all:
    @echo "[$$NOSUCHVAR_MAKE_RECIPE_LAB]"
EOF
    run_make
    ;;
  shellvar)
    case $variant in
      unset)
        mkfile Makefile <<'EOF'
all:
    @echo "make=$(SHELL) env=$$SHELL"
EOF
        ;;
      assigned)
        mkfile Makefile <<'EOF'
SHELL = /bin/sh
all:
    @echo "make=$(SHELL) env=$$SHELL"
EOF
        ;;
      exported)
        mkfile Makefile <<'EOF'
SHELL = /bin/sh
export SHELL
all:
    @echo "make=$(SHELL) env=$$SHELL"
EOF
        ;;
      *) bad_variant ;;
    esac
    SHELL=/nonexistent/env-shell "$make" 2>&1
    printf 'status=%s\n' "$?"
    ;;
  fastpath)
    cp "$here/parent_comm.sh" ./parent_comm.sh
    mkfile Makefile <<'EOF'
fast:
    @./parent_comm.sh
slow:
    @./parent_comm.sh; :
fast-missing:
    @nosuchcmd-xyz arg
slow-missing:
    @nosuchcmd-xyz $$$$
EOF
    case $variant in
      fast | slow | fast-missing | slow-missing)
        # RECIPE_SHELL is ignored here: these cases run with make's default SHELL.
        "$make" -s "$variant" 2>&1
        ;;
      shell-fast-missing)
        # A SHELL string that is not byte-for-byte the compiled-in default turns the fast path off.
        "$make" -s SHELL=sh fast-missing 2>&1
        ;;
      *) bad_variant ;;
    esac
    printf 'status=%s\n' "$?"
    ;;
  eager)
    mkfile Makefile <<'EOF'
all:
    @if [ -e flag ]; then echo flag-present-before-line-2; else echo flag-absent-before-line-2; fi
    @echo $(shell touch flag; echo expanded-by-make)
EOF
    run_make
    ;;
  bsnl)
    # One logical recipe line holding a single-quoted, a double-quoted, and an unquoted backslash-newline.
    mkfile Makefile <<'EOF'
all:
    @printf '%s|' 'a\
    b' "c\
    d" e\
    f; echo
EOF
    run_make
    ;;
  echo)
    mkfile Makefile <<'EOF'
all:
    @echo 'a\tb'; :
    @printf '%s\n' 'a\tb'; :
EOF
    run_make
    ;;
  sigterm)
    mkfile Makefile <<'EOF'
out:
    echo partial > $@; echo $$$$ > child.pid; exec /bin/sleep 30
EOF
    mkfile precious.mk <<'EOF'
.PRECIOUS: out
out:
    echo partial > $@; echo $$$$ > child.pid; exec /bin/sleep 30
EOF
    case $variant in
      default) makefile=Makefile ;;
      precious) makefile=precious.mk ;;
      *) bad_variant ;;
    esac
    # The test signals make itself, so $! must be make's pid. yash forks a subshell for an
    # asynchronous command that carries its own redirection and runs the command in a child of it,
    # so $! would name that subshell and the TERM would never reach make. Redirecting the shell's
    # own output around a plain "make &" gives every shell's $! the make process.
    exec 4>&1 5>&2 >log 2>&1
    if [ -n "$recipe_shell" ]; then
      "$make" "SHELL=$recipe_shell" -f "$makefile" &
    else
      "$make" -f "$makefile" &
    fi
    pid=$!
    exec 1>&4 2>&5 4>&- 5>&-
    tries=100
    while [ ! -s child.pid ] && [ "$tries" -gt 0 ]; do
      sleep 0.1
      tries=$((tries - 1))
    done
    if [ ! -s child.pid ]; then
      kill "$pid" 2>/dev/null
      printf 'error: the recipe never started\n'
      exit 1
    fi
    kill -TERM "$pid"
    {
      wait "$pid"
      st=$?
    } 2>/dev/null
    printf 'make-wait-status=%s\n' "$st"
    state=$(presence out)
    printf 'target-after=%s\n' "$state"
    deleting=$(grep -c 'Deleting file' log)
    printf 'deleting-message-lines=%s\n' "$deleting"
    cpid=$(cat child.pid)
    if kill -0 "$cpid" 2>/dev/null; then
      printf 'recipe-process=alive\n'
      kill "$cpid" 2>/dev/null
    else
      printf 'recipe-process=gone\n'
    fi
    ;;
  deleteonerror)
    case $variant in
      plain)
        mkfile Makefile <<'EOF'
out:
    @echo partial > $@; false
EOF
        ;;
      delete)
        mkfile Makefile <<'EOF'
.DELETE_ON_ERROR:
out:
    @echo partial > $@; false
EOF
        ;;
      *) bad_variant ;;
    esac
    run_make
    state=$(presence out)
    printf 'target-after=%s\n' "$state"
    ;;
  argmax)
    arg_max=$(getconf ARG_MAX)
    case $variant in
      small) n=100000 ;;
      big)
        # Exceed ARG_MAX so execve fails with E2BIG even when make splits arguments past
        # MAX_ARG_STRLEN (Debian's 0005-Fix-large-command-line-on-POSIX-systems.patch)
        # and on runners with a 16 MiB stack (4 MiB ARG_MAX), capped above Linux's 6 MiB limit.
        n=$((arg_max + 262144))
        [ "$n" -ge 3000000 ] || n=3000000
        [ "$n" -le 6553600 ] || n=6553600
        ;;
      *) bad_variant ;;
    esac
    head -c "$n" /dev/zero >zeros
    {
      printf 'all:\n\t@: '
      tr '\0' x <zeros
      printf '; echo line-ran-%s\n' "$n"
    } >Makefile
    rm -f zeros
    run_make
    printf 'arg_max=%s\n' "$arg_max"
    ;;
  *)
    printf 'error: unknown mode: %s\n' "$mode" >&2
    exit 2
    ;;
esac
