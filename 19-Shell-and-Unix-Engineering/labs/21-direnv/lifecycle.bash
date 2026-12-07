#!/usr/bin/env bash
# Probes of direnv's own behavior. direnv evaluates every .envrc under bash, so these probes run
# under bash whatever shell is under test. Each mode prints key=value lines computed from real state.
# usage: lifecycle.bash MODE ROOT
#   MODE: allow | samesecond | clobber | failing | sourceenv | prefix | ignored | gzenv | delete
set -u
mode=${1:?usage: lifecycle.bash MODE ROOT}
root=$(cd "${2:?usage: lifecycle.bash MODE ROOT}" && pwd -P) || exit 2
# shellcheck source=SCRIPTDIR/isolate.sh
. "${BASH_SOURCE[0]%/*}/isolate.sh"
lab_isolate "$root"
proj=$root/proj
mkdir -p "$proj"
cd "$proj" || exit 2

# apply: what the bash hook does at a prompt.
apply() {
  local out
  out=$(direnv export bash 2>/dev/null)
  eval "$out"
}
# run_export: one `direnv export bash`; stdout in $root/out, stderr in $root/err, status in $st.
run_export() {
  direnv export bash >"$root/out" 2>"$root/err"
  st=$?
}
# has FIXED_STRING FILE: succeed when FILE contains the string.
has() { grep -qF -- "$1" "$2"; }
val() { printf '%s=%s\n' "$1" "$2"; }
# report KEY CMD...: print KEY=yes when CMD succeeds, KEY=no otherwise.
report() {
  local key=$1 v
  shift
  if "$@"; then v=yes; else v=no; fi
  printf '%s=%s\n' "$key" "$v"
}
sha256_of() {
  local h
  if command -v sha256sum >/dev/null 2>&1; then
    h=$(sha256sum)
  else
    h=$(shasum -a 256)
  fi
  printf '%s\n' "${h%% *}"
}

case $mode in
  allow)
    allow_dir=$XDG_DATA_HOME/direnv/allow
    printf 'export FOO=foo\n' >.envrc
    direnv allow
    {
      printf '%s\n' "$proj/.envrc"
      cat .envrc
    } >"$root/hashin"
    want=$(sha256_of <"$root/hashin")
    report allow_file_is_sha256_of_path_newline_content test -f "$allow_dir/$want"
    body=$(cat "$allow_dir/$want")
    report allow_file_body_is_rc_path test "$body" = "$proj/.envrc"
    set -- "$allow_dir"/*
    val allow_entries_after_first_allow "$#"
    printf 'export FOO=edited\n' >.envrc
    run_export
    val edit_export_status "$st"
    report edit_is_blocked has 'is blocked' "$root/err"
    direnv allow
    set -- "$allow_dir"/*
    val allow_entries_after_second_allow "$#"
    direnv deny
    set -- "$allow_dir"/*
    val allow_entries_after_deny "$#"
    printf '%s\n' "$proj/.envrc" >"$root/hashin"
    dkey=$(sha256_of <"$root/hashin")
    report deny_file_is_sha256_of_path test -f "$XDG_DATA_HOME/direnv/deny/$dkey"
    run_export
    val deny_export_status "$st"
    report deny_prints_blocked_message has 'is blocked' "$root/err"
    report deny_exports_FOO has 'export FOO=' "$root/out"
    ;;
  samesecond)
    printf 'export FOO=one\n' >.envrc
    touch -t 202601010000.00 .envrc
    direnv allow
    apply
    val loaded_FOO "${FOO-unset}"
    printf 'export FOO=two\n' >.envrc
    touch -t 202601010000.00 .envrc
    run_export
    val same_mtime_export_status "$st"
    report same_mtime_stdout_empty test ! -s "$root/out"
    report same_mtime_stderr_empty test ! -s "$root/err"
    touch -t 202601010000.01 .envrc
    run_export
    report mtime_plus_one_second_is_noticed has 'is blocked' "$root/err"
    ;;
  clobber)
    printf 'PATH_add bin\nexport FOO=one\n' >.envrc
    direnv allow
    orig=$PATH
    apply
    case $PATH in
      "$proj/bin:"*) val path_gained_project_bin yes ;;
      *) val path_gained_project_bin no ;;
    esac
    PATH=$PATH:/lab-added
    cd "$root" || exit 2
    apply
    case :$PATH: in
      *:/lab-added:*) val later_path_edit_survives_unload yes ;;
      *) val later_path_edit_survives_unload no ;;
    esac
    report path_restored_to_value_before_load test "$PATH" = "$orig"
    val FOO_after_unload "${FOO-unset}"
    ;;
  failing)
    printf 'export FOO=partial\nexit 3\n' >.envrc
    direnv allow
    run_export
    val export_status "$st"
    report stderr_reports_exit_status has 'exit status 3' "$root/err"
    report stdout_carries_FOO has 'export FOO=' "$root/out"
    report stdout_records_DIRENV_FILE has 'export DIRENV_FILE=' "$root/out"
    out=$(<"$root/out")
    eval "$out"
    val FOO_after_eval "${FOO-unset}"
    run_export
    val second_export_status "$st"
    report second_export_stdout_empty test ! -s "$root/out"
    report second_export_stderr_empty test ! -s "$root/err"
    ;;
  sourceenv)
    mkdir -p "$root/other"
    printf 'export FROM_OTHER=yes\n' >"$root/other/.envrc"
    printf 'source_env ../other\n' >.envrc
    direnv allow
    set -- "$XDG_DATA_HOME"/direnv/allow/*
    val allow_entries "$#"
    apply
    val FROM_OTHER "${FROM_OTHER-unset}"
    printf 'export FROM_OTHER=changed\n' >"$root/other/.envrc"
    touch -t 203001010000.00 "$root/other/.envrc"
    apply
    val FROM_OTHER_after_edit_of_sourced_file "${FROM_OTHER-unset}"
    ;;
  prefix)
    mkdir -p "$XDG_CONFIG_HOME/direnv" "$root/proj-evil" "$root/elsewhere"
    printf '[whitelist]\nprefix = ["%s"]\n' "$proj" >"$XDG_CONFIG_HOME/direnv/direnv.toml"
    printf 'export EVIL=loaded\n' >"$root/proj-evil/.envrc"
    printf 'export OUTSIDE=loaded\n' >"$root/elsewhere/.envrc"
    cd "$root/proj-evil" || exit 2
    run_export
    report sibling_with_same_text_prefix_loads has 'export EVIL=' "$root/out"
    report sibling_with_same_text_prefix_is_blocked has 'is blocked' "$root/err"
    cd "$root/elsewhere" || exit 2
    run_export
    report unrelated_directory_loads has 'export OUTSIDE=' "$root/out"
    report unrelated_directory_is_blocked has 'is blocked' "$root/err"
    ;;
  ignored)
    cat >.envrc <<'RC'
echo chatter-on-stdout
export SHLVL=99 PWD=/lab-pwd OLDPWD=/lab-oldpwd PS1=lab-ps1
my_func() { :; }
export -f my_func
arr=(1 2)
[[ ${arr[1]} == 2 ]] && export BASHISM=ok
export SEEN_IN_ENVRC=$DIRENV_IN_ENVRC
RC
    direnv allow
    run_export
    report stdout_has_envrc_stdout has 'chatter-on-stdout' "$root/out"
    report stderr_has_envrc_stdout has 'chatter-on-stdout' "$root/err"
    report exports_SHLVL has 'export SHLVL=' "$root/out"
    report exports_PWD has 'export PWD=' "$root/out"
    report exports_OLDPWD has 'export OLDPWD=' "$root/out"
    report exports_PS1 has 'export PS1=' "$root/out"
    report exports_exported_function has 'BASH_FUNC' "$root/out"
    report exports_DIRENV_IN_ENVRC has 'export DIRENV_IN_ENVRC=' "$root/out"
    report exports_BASHISM has 'export BASHISM=' "$root/out"
    out=$(<"$root/out")
    eval "$out"
    val SEEN_IN_ENVRC "${SEEN_IN_ENVRC-unset}"
    val DIRENV_IN_ENVRC_here "${DIRENV_IN_ENVRC-unset}"
    report PWD_still_the_directory test "$PWD" = "$proj"
    ;;
  gzenv)
    printf 'export FOO=foo\n' >.envrc
    direnv allow
    apply
    for v in DIRENV_DIFF DIRENV_WATCHES; do
      value=${!v}
      case $value in
        eJ*) val "${v}_starts_with_zlib_header_in_base64" yes ;;
        *) val "${v}_starts_with_zlib_header_in_base64" no ;;
      esac
      rest=${value//[A-Za-z0-9_=-]/}
      report "${v}_is_urlsafe_base64_alphabet" test -z "$rest"
    done
    report DIRENV_DIR_is_dash_then_directory test "$DIRENV_DIR" = "-$proj"
    report DIRENV_FILE_is_rc_path test "$DIRENV_FILE" = "$proj/.envrc"
    ;;
  delete)
    printf 'export FOO=foo\n' >.envrc
    direnv allow
    apply
    val loaded_FOO "${FOO-unset}"
    rm .envrc
    apply
    val FOO_after_rm "${FOO-unset}"
    cd "$root" || exit 2
    apply
    val FOO_after_leaving "${FOO-unset}"
    ;;
  *)
    echo "lifecycle.bash: unknown mode '$mode'" >&2
    exit 2
    ;;
esac
