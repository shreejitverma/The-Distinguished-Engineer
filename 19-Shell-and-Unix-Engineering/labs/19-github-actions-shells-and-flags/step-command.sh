#!/bin/sh
# step-command: model of how actions/runner turns a step's `shell:` value into a command line.
# It follows Handlers/ScriptHandler.cs and Handlers/ScriptHandlerHelpers.cs (main branch, fetched
# 2026-11-29). Simplified model: it prints the command name where the runner resolves an absolute
# path through PATH, covers only the Linux and macOS rule for an unspecified shell, ignores the
# Windows defaults and the script-content fix-ups of cmd, pwsh and powershell, and trims only
# spaces where the runner trims all whitespace.
# Usage: step-command.sh HOST HAS_BASH [SHELL_SPEC]
#   HOST       host (step runs on the runner) or container (step runs through docker exec)
#   HAS_BASH   yes or no: whether `bash` is found on the runner's PATH
#   SHELL_SPEC the `shell:` value; empty or absent means unspecified
# Prints: exec=<command> args=<argument format> ext=<script file extension>
# Exit status: 0 on success, 1 when the format has no {0}, 2 on a usage error.

host=${1:?usage: step-command.sh HOST HAS_BASH [SHELL_SPEC]}
has_bash=${2:?usage: step-command.sh HOST HAS_BASH [SHELL_SPEC]}
spec=${3-}

case $host in
  host | container) ;;
  *)
    echo "step-command: HOST must be host or container" >&2
    exit 2
    ;;
esac
case $has_bash in
  yes | no) ;;
  *)
    echo "step-command: HAS_BASH must be yes or no" >&2
    exit 2
    ;;
esac

# default_args WORD: the argument format the runner uses for a built-in shell keyword.
default_args() {
  case $1 in
    bash) printf '%s\n' '--noprofile --norc -e -o pipefail {0}' ;;
    sh) printf '%s\n' '-e {0}' ;;
    python) printf '%s\n' '{0}' ;;
    pwsh | powershell) printf '%s\n' "-command \". '{0}'\"" ;;
    cmd) printf '%s\n' '/D /E:ON /V:OFF /S /C "CALL "{0}""' ;;
    *) printf '%s\n' '' ;;
  esac
}

# script_ext WORD: the temporary script's file extension, chosen from the command word alone.
script_ext() {
  case $1 in
    bash | sh) printf '%s\n' .sh ;;
    python) printf '%s\n' .py ;;
    pwsh | powershell) printf '%s\n' .ps1 ;;
    cmd) printf '%s\n' .cmd ;;
    *) printf '%s\n' '' ;;
  esac
}

if [ -z "$spec" ]; then
  # Unspecified: the arguments are always those of `sh`; only the command differs.
  word='sh'
  if [ "$host" = host ] && [ "$has_bash" = yes ]; then
    command_name=bash
  else
    command_name='sh'
  fi
  fmt=$(default_args sh)
else
  # ParseShellOptionString: split at the first space only.
  case $spec in
    *" "*)
      word=${spec%% *}
      rest=${spec#* }
      ;;
    *)
      word=$spec
      rest=
      ;;
  esac
  rest=${rest#"${rest%%[! ]*}"}
  command_name=$word
  fmt=$rest
  if [ -z "$fmt" ]; then
    fmt=$(default_args "$word")
  fi
fi

case $fmt in
  *"{0}"*) ;;
  *)
    echo "step-command: invalid shell option: the shell must be a built-in or a format string containing '{0}'" >&2
    exit 1
    ;;
esac

ext=$(script_ext "$word")
printf 'exec=%s args=%s ext=%s\n' "$command_name" "$fmt" "$ext"
