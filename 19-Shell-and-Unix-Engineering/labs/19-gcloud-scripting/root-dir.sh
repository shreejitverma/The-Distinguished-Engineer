#!/bin/sh
# root-dir.sh PATH: print the install root that gcloud's own launcher computes for PATH.
# Adapted from bin/gcloud in google-cloud-sdk 594.0.1 (Apache-2.0).
# The root function is reformatted and quotes its lookup argument.
# The final call takes its argument from "$1" instead of "$0".

_cloudsdk_which() {
  # shellcheck disable=SC2230 # reproduce the shipped launcher lookup and fallback
  which "$1" 2>/dev/null || command -v "$1" 2>/dev/null
}

# Determines the real cloud sdk root dir given the script path.
# Would be easier with a portable "readlink -f".
_cloudsdk_root_dir() {
  case $1 in
    /*)
      _cloudsdk_path=$1
      ;;
    */*)
      _cloudsdk_path=$PWD/$1
      ;;
    *)
      _cloudsdk_path=$(_cloudsdk_which "$1")
      case $_cloudsdk_path in
        /*) ;;
        *) _cloudsdk_path=$PWD/$_cloudsdk_path ;;
      esac
      ;;
  esac
  _cloudsdk_dir=0
  while :; do
    while _cloudsdk_link=$(readlink "$_cloudsdk_path"); do
      case $_cloudsdk_link in
        /*) _cloudsdk_path=$_cloudsdk_link ;;
        *) _cloudsdk_path=$(dirname "$_cloudsdk_path")/$_cloudsdk_link ;;
      esac
    done
    case $_cloudsdk_dir in
      1) break ;;
      *) ;;
    esac
    if [ -d "${_cloudsdk_path}" ]; then
      break
    fi
    _cloudsdk_dir=1
    _cloudsdk_path=$(dirname "$_cloudsdk_path")
  done
  while :; do
    case $_cloudsdk_path in
      */)
        _cloudsdk_path=$(dirname "$_cloudsdk_path/.")
        ;;
      */.)
        _cloudsdk_path=$(dirname "$_cloudsdk_path")
        ;;
      */bin)
        dirname "$_cloudsdk_path"
        break
        ;;
      *)
        echo "$_cloudsdk_path"
        break
        ;;
    esac
  done
}

_cloudsdk_root_dir "$1"
