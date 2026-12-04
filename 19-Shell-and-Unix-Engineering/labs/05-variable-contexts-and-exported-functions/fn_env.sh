#!/usr/bin/env bash
# Probes how a shell encodes an exported function in the environment and how a child bash imports it.
# Usage: fn_env.sh MODE
#   encode      export a function in a subshell; report the status and what an external process sees
#   comments    export a function whose source has a comment and odd spacing; show the text that travels
#   import      a child bash runs a function exported by this shell
#   inject      a child bash receives a crafted BASH_FUNC_x%% value with a command after the definition
#   oldstyle    a child bash receives the pre-2014 "name=() { ... }" encoding
#   privileged  a child "bash -p" receives an exported function
#   posixname   a child "bash --posix" receives an exported function whose name is not an identifier
#   unexport    "export -nf" removes a function from the environment
# The child is the bash running this script ($BASH) or, from another shell, the bash found on PATH.
# Every mode prints key=value words computed from what the shell and its children did.

mode=${1-}
bashbin=${BASH:-bash}

# env_entry NAME: print the environment string value of NAME as an external process sees it, or NONE.
env_entry() {
  ev_val=$(printenv "$1") || ev_val=NONE
  printf '%s' "$ev_val"
}

hello() { echo "hi from hello"; }

case $mode in
  encode)
    command export -f hello 2>/dev/null
    echo "export-status=$?"
    entry=$(env_entry 'BASH_FUNC_hello%%')
    first=$(printf '%s\n' "$entry" | head -n 1)
    echo "first-line=[${first}]"
    plain=$(env_entry hello)
    echo "plain-name=$plain"
    ;;
  comments)
    spaced() {
      # a comment that must not travel
      echo "spaced"
      if true; then echo yes; fi
    }
    command export -f spaced 2>/dev/null
    entry=$(env_entry 'BASH_FUNC_spaced%%')
    case $entry in
      *"a comment"*) echo "comment=kept" ;;
      *) echo "comment=dropped" ;;
    esac
    case $entry in
      *"if true; then"*) echo "reprinted=yes" ;;
      *) echo "reprinted=no" ;;
    esac
    ;;
  import)
    command export -f hello 2>/dev/null
    out=$("$bashbin" -c 'hello' 2>&1 </dev/null)
    echo "child-status=$? child-out=[$out]"
    ;;
  inject)
    out=$(env 'BASH_FUNC_x%%=() { echo imported-x; }; echo INJECTED' "$bashbin" -c 'echo child-ran; x' 2>&1 </dev/null)
    case $out in
      *INJECTED*) echo "injected=ran" ;;
      *) echo "injected=blocked" ;;
    esac
    case $out in
      *imported-x*) echo "function=defined" ;;
      *) echo "function=undefined" ;;
    esac
    case $out in
      *child-ran*) echo "child=ran" ;;
      *) echo "child=did-not-run" ;;
    esac
    ;;
  oldstyle)
    out=$(env 'x=() { echo oldstyle; }' "$bashbin" -c 'x' 2>&1 </dev/null)
    case $out in
      *oldstyle*) echo "oldstyle=imported" ;;
      *) echo "oldstyle=ignored" ;;
    esac
    ;;
  privileged)
    command export -f hello 2>/dev/null
    out=$("$bashbin" -p -c 'hello' 2>&1 </dev/null)
    case $out in
      *"hi from hello"*) echo "privileged=imported" ;;
      *) echo "privileged=ignored" ;;
    esac
    ;;
  posixname)
    if [ -z "${BASH_VERSION-}" ]; then
      echo "exporter=not-bash"
      exit 0
    fi
    # Make the exporter use default mode, even when the matrix invokes bash as sh.
    # shellcheck disable=SC3040 # this option is Bash-only and guarded above
    set +o posix
    eval 'dashed-name() { echo dashed; }'
    command export -f dashed-name 2>/dev/null
    out=$("$bashbin" -c 'dashed-name' 2>&1 </dev/null)
    case $out in
      *dashed) echo "default-mode=imported" ;;
      *) echo "default-mode=ignored" ;;
    esac
    out=$("$bashbin" --posix -c 'dashed-name' 2>&1 </dev/null)
    case $out in
      *"error importing function definition"*) echo "posix-mode=refused" ;;
      *dashed) echo "posix-mode=imported" ;;
      *) echo "posix-mode=other" ;;
    esac
    ;;
  unexport)
    command export -f hello 2>/dev/null
    before=$(env_entry 'BASH_FUNC_hello%%')
    command export -nf hello 2>/dev/null
    after=$(env_entry 'BASH_FUNC_hello%%')
    case $before in
      "() {"*) echo "before=exported" ;;
      *) echo "before=$before" ;;
    esac
    echo "after=$after"
    ;;
  *)
    echo "usage: fn_env.sh encode|comments|import|inject|oldstyle|privileged|posixname|unexport" >&2
    exit 2
    ;;
esac
