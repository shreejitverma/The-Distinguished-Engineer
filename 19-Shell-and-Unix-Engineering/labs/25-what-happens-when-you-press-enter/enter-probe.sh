#!/bin/sh
# enter-probe: probes of what a shell does between reading a command and reporting its status.
# Usage: enter-probe.sh MODE DIR
#   MODE is one of: fork, status, search, enoexec, shebang, redirect.
#   DIR is an existing scratch directory (the bats test directory); the probe only creates files in it.
# Every mode prints key=value lines that the bats file asserts.
mode=${1:?usage: enter-probe.sh MODE DIR}
dir=${2:?usage: enter-probe.sh MODE DIR}

case $mode in
  fork)
    # An external command runs in a child: its parent is this shell, and its pid is not ours.
    /bin/sh -c 'echo $PPID' >"$dir/child-ppid"
    /bin/sh -c 'echo $$' >"$dir/child-pid"
    read -r child_ppid <"$dir/child-ppid"
    read -r child_pid <"$dir/child-pid"
    if [ "$child_ppid" = "$$" ]; then ppid_is_shell=yes; else ppid_is_shell=no; fi
    if [ "$child_pid" != "$$" ]; then pid_differs=yes; else pid_differs=no; fi
    printf 'ppid_is_shell=%s pid_differs=%s\n' "$ppid_is_shell" "$pid_differs"
    ;;
  status)
    # The status the shell reports comes from the wait status of the child, or from the search.
    /bin/sh -c 'exit 7'
    printf 'exit_code=%s\n' "$?"
    nosuchcommand-enter-probe 2>/dev/null
    printf 'not_found=%s\n' "$?"
    : >"$dir/not-executable"
    "$dir/not-executable" 2>/dev/null
    printf 'not_executable=%s\n' "$?"
    /bin/sh -c 'kill -KILL $$'
    printf 'killed_by_sigkill=%s\n' "$?"
    ;;
  search)
    # Command search: PATH order, then a function beats PATH, and `command` skips the function.
    mkdir "$dir/bin1" "$dir/bin2"
    printf '#!/bin/sh\necho from-bin1\n' >"$dir/bin1/ep_cmd"
    printf '#!/bin/sh\necho from-bin2\n' >"$dir/bin2/ep_cmd"
    chmod +x "$dir/bin1/ep_cmd" "$dir/bin2/ep_cmd"
    orig_path=$PATH
    PATH="$dir/bin1:$dir/bin2:$orig_path"
    # Run in the current shell (not a command substitution) so a remembered location would persist.
    ep_cmd >"$dir/first"
    read -r first <"$dir/first"
    printf 'first_path_entry=%s\n' "$first"
    # Assigning PATH forgets any remembered location, so the next search starts again (XCU 2.9.1.4).
    PATH="$dir/bin2:$dir/bin1:$orig_path"
    ep_cmd >"$dir/second"
    read -r second <"$dir/second"
    printf 'after_path_assignment=%s\n' "$second"
    ep_cmd() { echo from-function; }
    out=$(ep_cmd)
    printf 'function_beats_path=%s\n' "$out"
    out=$(command ep_cmd)
    printf 'command_skips_function=%s\n' "$out"
    ;;
  enoexec)
    # An executable file with no #! line: the kernel answers ENOEXEC and the shell takes over.
    cat >"$dir/no-shebang" <<'SCRIPT'
printf 'ran:%s\n' "${BASH_VERSION:+bash}${ZSH_VERSION:+zsh}${KSH_VERSION:+ksh}${YASH_VERSION:+yash}${POSH_VERSION:+posh}${BB_ASH_VERSION:+ash}"
SCRIPT
    chmod +x "$dir/no-shebang"
    printf 'self=%s\n' "${BASH_VERSION:+bash}${ZSH_VERSION:+zsh}${KSH_VERSION:+ksh}${YASH_VERSION:+yash}${POSH_VERSION:+posh}${BB_ASH_VERSION:+ash}"
    "$dir/no-shebang"
    printf 'status=%s\n' "$?"
    # What /bin/sh is on this machine, by the same marker: dash and zsh hand an ENOEXEC file to it.
    out=$(/bin/sh -c 'printf %s "${BASH_VERSION:+bash}${ZSH_VERSION:+zsh}${KSH_VERSION:+ksh}${YASH_VERSION:+yash}${POSH_VERSION:+posh}${BB_ASH_VERSION:+ash}"')
    printf 'bin_sh=%s\n' "$out"
    ;;
  shebang)
    # A #! line is handled by the kernel: /bin/echo becomes the interpreter and receives the script path.
    printf '#!/bin/echo\nignored\n' >"$dir/shebang-script"
    chmod +x "$dir/shebang-script"
    "$dir/shebang-script" one 'two words'
    printf 'status=%s\n' "$?"
    ;;
  redirect)
    # Words expand first, then the redirection is opened; a failed open means the command never runs.
    note_expansion() { echo expanded-first >&2; }
    # shellcheck disable=SC2312 # the substitution runs only for its stderr side effect
    touch "$dir/command-ran" "$(note_expansion)" >"$dir/no-such-dir/out" 2>/dev/null
    st=$?
    if [ "$st" -ne 0 ]; then echo redirect_status_nonzero=yes; else echo redirect_status_nonzero=no; fi
    if [ -e "$dir/command-ran" ]; then echo command_ran=yes; else echo command_ran=no; fi
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
