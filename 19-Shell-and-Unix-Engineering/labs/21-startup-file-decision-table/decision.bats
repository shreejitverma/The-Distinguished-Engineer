#!/usr/bin/env bats
# The startup-file decision table, measured: which per-user and ENV files each shell reads for each
# combination of login and interactive. Each test runs decision-probe.sh under the shell under test,
# and the probe starts the shell under test in the mode; the probe prints three lines:
#   lines[0]  trace: the startup files that ran, in order ("-" for none)
#   lines[1]  body: interactive=yes|no, computed by the shell from $-
#   lines[2]  status: the shell's exit status

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/decision-probe.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
}

# probe MODE [SHELL_ARG...]: run the probe under the shell under test, starting the shell under test in MODE.
probe() {
  local mode=$1
  shift
  lab_shell_words
  run_lab "$PROBE" "$mode" "${LAB_SHELL_WORDS[@]}" "$@"
}

# startup_family: lab_shell_family, with bash started under the name sh reported as bash-sh,
# because bash picks its startup files from the basename of argv[0] (shell.c, set_shell_name).
startup_family() {
  local family
  family=$(lab_shell_family)
  lab_shell_words
  if [ "$family" = bash ] && [ "${LAB_SHELL_WORDS[0]##*/}" = sh ]; then
    family=bash-sh
  fi
  printf '%s\n' "$family"
}

# trace_for MODE: print the trace the shell under test must produce in MODE, or fail loudly.
# bash named sh and zsh emulating sh follow the sh family, so they share the sh column with dash.
trace_for() {
  local sh_family family_now
  family_now=$(startup_family)
  case ${family_now}:$1 in
    bash:plain) echo "BASH_ENV" ;;
    bash:i | bash:noenv-i) echo "bashrc" ;;
    bash:l) echo "bash_profile BASH_ENV" ;;
    bash:li | bash:argv0-i | bash:zdotdir) echo "bash_profile" ;;
    bash:nested) echo "BASH_ENV BASH_ENV BASH_ENV BASH_ENV" ;;
    zsh:plain) echo "zshenv" ;;
    zsh:i | zsh:noenv-i) echo "zshenv zshrc" ;;
    zsh:l) echo "zshenv zprofile zlogin" ;;
    zsh:li | zsh:argv0-i) echo "zshenv zprofile zshrc zlogin" ;;
    zsh:zdotdir) echo "zd-zshenv zd-zprofile zd-zshrc zd-zlogin" ;;
    zsh:nested) echo "zshenv zshenv zshenv zshenv" ;;
    yash:plain | yash:nested) echo "-" ;;
    yash:i | yash:noenv-i) echo "yashrc" ;;
    yash:l) echo "yash_profile" ;;
    yash:li | yash:argv0-i | yash:zdotdir) echo "yash_profile yashrc" ;;
    posh:plain | posh:i | posh:noenv-i | posh:nested) echo "-" ;;
    posh:l | posh:li | posh:argv0-i | posh:zdotdir) echo "profile" ;;
    bash-sh:* | zsh-sh:* | dash:* | busybox:* | mksh:* | ksh93:*)
      sh_family=$family_now
      case $1 in
        plain | nested) echo "-" ;;
        i) echo "ENV" ;;
        l) echo "profile" ;;
        li | argv0-i | zdotdir) echo "profile ENV" ;;
        noenv-i)
          # ksh93 and mksh name a default rc file; the others read nothing without ENV.
          case $sh_family in
            ksh93) echo "kshrc" ;;
            mksh) echo "mkshrc" ;;
            *) echo "-" ;;
          esac
          ;;
        *)
          echo "no expectation for mode $1" >&2
          return 1
          ;;
      esac
      ;;
    *)
      echo "no expectation for ${family_now}:$1" >&2
      return 1
      ;;
  esac
}

# check MODE [SHELL_ARG...]: run the probe in MODE and require the trace trace_for gives.
check() {
  local want
  want=$(trace_for "$1")
  probe "$@"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "trace: $want" ]
  [ "${lines[2]}" = "status: 0" ]
}

@test "the probe rejects a mode it does not offer" {
  probe nonsense
  [ "$status" -eq 2 ]
  [[ $output == *"unknown mode 'nonsense'"* ]]
}

@test "no flags: only bash (BASH_ENV) and zsh (.zshenv) read anything" {
  check plain
  [ "${lines[1]}" = "body: interactive=no" ]
}

@test "-i: bash reads .bashrc, zsh .zshenv then .zshrc, yash .yashrc, the sh family ENV, posh nothing" {
  check i
  [ "${lines[1]}" = "body: interactive=yes" ]
}

@test "-l -c: a login shell reads its profile family even when it is not interactive" {
  check l
  [ "${lines[1]}" = "body: interactive=no" ]
}

@test "-l -i: bash stops at the profile, zsh reads all four files, the sh family reads profile then ENV" {
  check li
  [ "${lines[1]}" = "body: interactive=yes" ]
}

@test "argv[0] starting with a dash makes the same login shell as -l" {
  probe li
  [ "$status" -eq 0 ]
  local with_l=${lines[0]}
  check argv0-i
  [ "${lines[0]}" = "$with_l" ]
}

@test "without ENV, ksh93 reads ~/.kshrc and mksh ~/.mkshrc; dash, BusyBox ash, and sh-mode shells read nothing" {
  check noenv-i
}

@test "ZDOTDIR moves every zsh user file, .zshenv included; sh-mode zsh ignores it" {
  check zdotdir
}

@test "off switches: zsh -f, bash --noprofile --norc, yash --noprofile --norcfile, ksh93 --norc; -f is noglob elsewhere" {
  local family want
  family=$(startup_family)
  case $family in
    bash)
      probe li --noprofile --norc
      want=-
      ;;
    bash-sh)
      # --norc is not consulted for an interactive shell named sh, so ENV still runs.
      probe li --noprofile --norc
      want=ENV
      ;;
    zsh)
      probe li -f
      want=-
      ;;
    yash)
      probe li --noprofile --norcfile
      want=-
      ;;
    ksh93)
      # --norc turns off the rc option (ksh93 sh.1), which is on by default for interactive shells.
      probe li --norc
      want=profile
      ;;
    zsh-sh | dash | busybox | mksh | posh)
      # -f is noglob here (and in sh-mode zsh), so every startup file still runs.
      probe li -f
      want=$(trace_for li)
      ;;
    *) false ;;
  esac
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "trace: $want" ]
}

@test "each nested shell reads the same files again: BASH_ENV in bash, .zshenv in zsh" {
  check nested
  [ "${lines[1]}" = "body: interactive=no" ]
}

@test "the bash_profile bridge runs .bashrc once for a login terminal and not for -l -c" {
  export PROBE_BRIDGE=1
  local mode got want
  case $(startup_family) in
    bash)
      probe li
      [ "${lines[0]}" = "trace: bash_profile bashrc" ]
      probe i
      [ "${lines[0]}" = "trace: bashrc" ]
      probe l
      [ "${lines[0]}" = "trace: bash_profile BASH_ENV" ]
      ;;
    bash-sh | zsh | zsh-sh | dash | busybox | mksh | ksh93 | yash | posh)
      # No other family reads ~/.bash_profile, so the bridge changes nothing.
      for mode in li i l; do
        probe "$mode"
        got=${lines[0]}
        want=$(trace_for "$mode")
        [ "$got" = "trace: $want" ]
      done
      ;;
    *) false ;;
  esac
}

@test "started as sh, every family converges on profile then ENV, except yash (ENV only) and posh (profile only)" {
  probe sh-li
  [ "$status" -eq 0 ]
  case $(startup_family) in
    bash | bash-sh | zsh | zsh-sh | dash | busybox | mksh | ksh93) [ "${lines[0]}" = "trace: profile ENV" ] ;;
    yash) [ "${lines[0]}" = "trace: ENV" ] ;;
    posh) [ "${lines[0]}" = "trace: profile" ] ;;
    *) false ;;
  esac
}
