#!/usr/bin/env bats
# What `eval "$(zoxide init ...)"` installs, and how it behaves in each shell family.
# init_probe.sh runs under the shell being tested (run_lab); the init flavour follows the family:
# bash and native zsh get their own template, every other family gets the POSIX one.

# shellcheck disable=SC2016,SC2312,SC2030,SC2031 # code strings belong to the shell under test; bats runs each test in its own subshell

setup() {
  load ../lib/lab
  load helper
  zo_setup
  PROBE=$LAB_DIR/init_probe.sh
  FAMILY=$(lab_shell_family)
  # bash run as sh is in POSIX mode, where bash 3.2 rejects the bash template's process
  # substitution, and an sh startup file would use the POSIX template anyway.
  lab_shell_words
  if [ "$FAMILY" = bash ] && [ "${LAB_SHELL_WORDS[0]##*/}" = sh ]; then
    FAMILY=bash-sh
  fi
  case $FAMILY in
    bash) INIT=(bash) ;;
    zsh) INIT=(zsh) ;;
    bash-sh | zsh-sh | dash | busybox | posh | mksh | ksh93 | yash) INIT=(posix --hook prompt) ;;
    *) false ;;
  esac
}

@test "z with an existing directory goes straight there, without the database" {
  run_lab "$PROBE" direct "${INIT[@]}"
  [ "$status" -eq 0 ]
  [ "$output" = "rc=0 pwd=/alpha" ]
}

@test "z KEYWORD jumps to the highest-ranked match" {
  run_lab "$PROBE" keyword "${INIT[@]}"
  [ "$status" -eq 0 ]
  [ "$output" = "pwd=/home/proj-y" ]
}

@test "z KEYWORD again excludes the current directory, so it rotates to the next match" {
  run_lab "$PROBE" rotate "${INIT[@]}"
  [ "$status" -eq 0 ]
  [ "$output" = "first=/home/proj-y second=/work/proj-x" ]
}

@test "z with no arguments goes home and z - returns to the previous directory" {
  run_lab "$PROBE" noargs "${INIT[@]}"
  [ "$status" -eq 0 ]
  [ "$output" = "at_home=yes" ]
  run_lab "$PROBE" dash "${INIT[@]}"
  [ "$status" -eq 0 ]
  [ "$output" = "pwd=/alpha" ]
}

@test "z with an unmatched keyword fails with status 1 and stays put" {
  run_lab "$PROBE" nomatch "${INIT[@]}"
  [ "$status" -eq 0 ]
  [ "$output" = "rc=1 pwd=" ]
}

@test "a directory name with spaces, glob characters, a dollar sign and quotes survives the jump" {
  run_lab "$PROBE" names "${INIT[@]}"
  [ "$status" -eq 0 ]
  [ "$output" = "pwd=/odd dir *[x] \$HOME 'q'" ]
}

@test "_ZO_ECHO=1 makes z print the directory it entered" {
  export _ZO_ECHO=1
  run_lab "$PROBE" echo "${INIT[@]}"
  [ "$status" -eq 0 ]
  [ "$output" = "$LAB_ROOT/alpha" ]
}

@test "--cmd renames z and zi, --no-cmd keeps only the __zoxide_ functions" {
  run_lab "$PROBE" defined "${INIT[@]}"
  [ "$output" = "z=yes zi=yes j=no ji=no __zoxide_z=yes " ]
  run_lab "$PROBE" defined "${INIT[@]}" --cmd j
  [ "$output" = "z=no zi=no j=yes ji=yes __zoxide_z=yes " ]
  run_lab "$PROBE" defined "${INIT[@]}" --no-cmd
  [ "$output" = "z=no zi=no j=no ji=no __zoxide_z=yes " ]
}

@test "the hook function records the current directory" {
  run_lab "$PROBE" hook "${INIT[@]}"
  [ "$status" -eq 0 ]
  [ "$output" = "alpha_listed=yes" ]
}

@test "bash skips the hook while its history is off (zoxide 0.10.0 and later), which is how every script runs; no other family checks" {
  run_lab "$PROBE" hook_nohistory "${INIT[@]}"
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash)
      # The [[ -o history ]] check arrived in 0.10.0 (changelog: "Bash: don't add to the database
      # when history is disabled"); 0.9.x, as packaged by Alpine 3.22 and Debian 13, adds regardless.
      if zo_at_least 0.10.0; then
        [ "$output" = "alpha_listed=no" ]
      else
        [ "$output" = "alpha_listed=yes" ]
      fi
      ;;
    zsh | zsh-sh | bash-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$output" = "alpha_listed=yes" ] ;;
    *) false ;;
  esac
}

@test "native zsh with the default pwd hook records a directory on a plain cd, even in a script" {
  run_lab "$PROBE" autoadd "${INIT[@]}"
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh) [ "$output" = "alpha_listed=yes" ] ;;
    bash | zsh-sh | bash-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$output" = "alpha_listed=no" ] ;;
    *) false ;;
  esac
}

@test "the bash hook preserves the status of the command before the prompt; the others return the status of zoxide add" {
  run_lab "$PROBE" status "${INIT[@]}"
  [ "$status" -eq 0 ]
  case $FAMILY in
    bash) [ "$output" = "after=7" ] ;;
    zsh | zsh-sh | bash-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$output" = "after=0" ] ;;
    *) false ;;
  esac
}

@test "evaluating the init text twice registers the hook once, except where the guard pattern misfires" {
  run_lab "$PROBE" twice "${INIT[@]}"
  [ "$status" -eq 0 ]
  # ${PS1#*\$(__zoxide_hook)} does not strip in ksh93u+ 2012 or mksh R59, so their guard never sees
  # the hook already in PS1; ksh93u+m 1.0.10 strips it (both measured with the template's guard).
  case $FAMILY in
    ksh93)
      case $(lab_shell_version) in
        *93u+m*) [ "$output" = "hook_registrations=1" ] ;;
        *) [ "$output" = "hook_registrations=2" ] ;;
      esac
      ;;
    mksh) [ "$output" = "hook_registrations=2" ] ;;
    bash | zsh | zsh-sh | bash-sh | dash | busybox | posh | yash) [ "$output" = "hook_registrations=1" ] ;;
    *) false ;;
  esac
}

@test "the POSIX template inside native zsh cannot change directory, because zsh's command skips the cd builtin" {
  run_lab "$PROBE" direct posix --hook prompt
  [ "$status" -eq 0 ]
  case $FAMILY in
    zsh)
      # The last line is the probe's report; zsh may print "command not found: cd" before it.
      last=${lines[${#lines[@]} - 1]}
      [ "$last" = "rc=0 pwd=" ] || [ "$last" = "rc=127 pwd=" ] || [ "$last" = "rc=1 pwd=" ]
      ;;
    bash | zsh-sh | bash-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$output" = "rc=0 pwd=/alpha" ] ;;
    *) false ;;
  esac
}

@test "posix init with the default pwd hook prints a refusal instead of a hook" {
  run_lab_c 'zoxide init posix | grep -c "PWD hooks are not supported on POSIX shells"'
  [ "$status" -eq 0 ]
  [ "$output" = 1 ]
}

@test "zsh and bash register different hooks for --hook pwd and --hook prompt" {
  # The registration line is indented inside a guard in zoxide 0.9.3 and at column 1 in 0.10.0.
  run_lab_c 'zoxide init zsh | grep -c "^[[:space:]]*chpwd_functions+=(__zoxide_hook)"; zoxide init zsh --hook prompt | grep -c "^[[:space:]]*precmd_functions+=(__zoxide_hook)"; zoxide init zsh --hook none | grep -c "functions+=(__zoxide_hook)"'
  [ "$output" = "1
1
0" ]
}

@test "init only prints text: it does not open or create the database" {
  run_lab_c 'zoxide init bash >/dev/null && zoxide init zsh >/dev/null && zoxide init posix >/dev/null && ls -A "$_ZO_DATA_DIR" | wc -l | tr -d " "'
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
}

@test "an unknown shell name is rejected" {
  run_lab_c 'zoxide init no-such-shell >/dev/null 2>&1'
  [ "$status" -ne 0 ]
}
