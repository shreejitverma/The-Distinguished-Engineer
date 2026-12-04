#!/bin/sh
# shellcheck shell=sh
# A POSIX sh model of the nixpkgs generic builder (pkgs/stdenv/generic/setup.sh).
# Source it; do not execute it.
# It models runHook, runPhase, definePhases, genericBuild and the EXIT handler.
# It replaces bash-only constructs with POSIX ones:
#   ${!name}          -> eval "x=\${$name-}"
#   declare -F name   -> command -v name prints just "name" for a function
#   arrays like fooHooks -> a space-separated list of function names

# Native zsh does not split unquoted parameters; the library relies on splitting.
if [ -n "${ZSH_VERSION-}" ]; then
  setopt sh_word_split
fi

# _isfunc NAME: succeed when NAME is a function, builtin or keyword (not an external file).
_isfunc() {
  _if_found=$(command -v "$1" 2>/dev/null) || return 1
  case $_if_found in
    "$1") return 0 ;;
    *) return 1 ;;
  esac
}

# _callHook NAME_OR_TEXT: call a function, else eval the text.
# The eval runs inside this function, so `return` in the text leaves only the hook.
_callHook() {
  if _isfunc "$1"; then
    "$1"
  else
    eval "$1"
  fi
}

# _callImplicitHook NAME: the function NAME, else the text in the variable NAME, else nothing.
_callImplicitHook() {
  if _isfunc "$1"; then
    "$1"
  else
    eval "_ci_text=\${$1-}"
    if [ -n "$_ci_text" ]; then
      _callHook "$_ci_text"
    fi
  fi
}

# runHook NAME: run the implicit hook NAME, then every entry of the list NAME-without-Hook + "Hooks".
runHook() {
  eval "_rh_list=\${${1%Hook}Hooks-}"
  _rh_name=$1
  # shellcheck disable=SC2086,SC2248,SC2154 # the list is space separated by design and assigned by the eval above
  set -- $_rh_list
  _callImplicitHook "$_rh_name" || return $?
  # "for _rh_h; do", not "in "$@"": posh aborts on an empty "$@" under set -u.
  for _rh_h; do
    _callHook "$_rh_h" || return $?
  done
  return 0
}

unpackPhase() {
  runHook preUnpack
  : "${sourceRoot:=pkg-1.0}"
  mkdir -p "$sourceRoot"
  echo "default unpackPhase: sourceRoot=$sourceRoot"
  runHook postUnpack
}

patchPhase() {
  runHook prePatch
  echo "default patchPhase"
  runHook postPatch
}

configurePhase() {
  runHook preConfigure
  echo "default configurePhase"
  runHook postConfigure
}

buildPhase() {
  runHook preBuild
  echo "default buildPhase"
  runHook postBuild
}

checkPhase() {
  runHook preCheck
  echo "default checkPhase"
  runHook postCheck
}

installPhase() {
  runHook preInstall
  # shellcheck disable=SC2154 # out is an attribute of the derivation, set by the environment
  mkdir -p "$out"
  echo "default installPhase"
  runHook postInstall
}

fixupPhase() {
  runHook preFixup
  echo "default fixupPhase"
  runHook postFixup
}

installCheckPhase() {
  runHook preInstallCheck
  echo "default installCheckPhase"
  runHook postInstallCheck
}

distPhase() {
  runHook preDist
  echo "default distPhase"
  runHook postDist
}

# runPhase NAME: skip by the dont*/do* switches, then run the variable's text or the function.
# Like the original, a switch counts as set when it is non-empty, whatever its value.
runPhase() {
  _rp_cur=$1
  case $_rp_cur in
    "" | *[!A-Za-z0-9_]*)
      echo "runPhase: invalid phase name '$_rp_cur'" >&2
      return 1
      ;;
    *) ;;
  esac
  case $_rp_cur in
    unpackPhase) [ -z "${dontUnpack-}" ] || return 0 ;;
    patchPhase) [ -z "${dontPatch-}" ] || return 0 ;;
    configurePhase) [ -z "${dontConfigure-}" ] || return 0 ;;
    buildPhase) [ -z "${dontBuild-}" ] || return 0 ;;
    checkPhase) [ -n "${doCheck-}" ] || return 0 ;;
    installPhase) [ -z "${dontInstall-}" ] || return 0 ;;
    fixupPhase) [ -z "${dontFixup-}" ] || return 0 ;;
    installCheckPhase) [ -n "${doInstallCheck-}" ] || return 0 ;;
    distPhase) [ -n "${doDist-}" ] || return 0 ;;
    *) ;;
  esac
  echo "Running phase: $_rp_cur"
  # The original is eval "${!curPhase:-$curPhase}": the variable's text wins over the function.
  eval "_rp_text=\${$_rp_cur-}"
  if [ -n "$_rp_text" ]; then
    eval "$_rp_text"
  else
    eval "$_rp_cur"
  fi
  if [ "$_rp_cur" = unpackPhase ]; then
    cd -- "${sourceRoot:-.}" || return
  fi
}

definePhases() {
  if [ -z "${phases-}" ]; then
    phases="${prePhases-} unpackPhase patchPhase ${preConfigurePhases-} configurePhase ${preBuildPhases-} buildPhase checkPhase ${preInstallPhases-} installPhase ${preFixupPhases-} fixupPhase installCheckPhase ${preDistPhases-} distPhase ${postPhases-}"
  fi
}

printPhases() {
  definePhases
  # shellcheck disable=SC2086,SC2248 # phase names are split on whitespace by design
  for _pp_p in $phases; do
    printf '%s\n' "$_pp_p"
  done
}

genericBuild() {
  if [ -n "${buildCommand-}" ]; then
    eval "$buildCommand"
    return
  fi
  definePhases
  # shellcheck disable=SC2086,SC2248 # phase names are split on whitespace by design
  for _gb_phase in $phases; do
    runPhase "$_gb_phase"
  done
}

# The original traps EXIT: failureHook on a non-zero status, exitHook on success.
_exitHandler() {
  _eh_code=$?
  set +e
  if [ "$_eh_code" -ne 0 ]; then
    runHook failureHook
  else
    runHook exitHook
  fi
  exit "$_eh_code"
}
trap _exitHandler EXIT
