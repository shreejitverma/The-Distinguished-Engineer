#!/bin/sh
# shellcheck shell=dash
# Probes how the shell under test scopes variables around shell functions.
# Usage: scope_probe.sh MODE
#   dynamic       callee sees and changes the caller's local variable
#   bare-local    "local NAME" with no value, shadowing a global that has one
#   unset-callee  a callee unsets the caller's local variable
#   unset-same    unset then re-assign a local inside the declaring function
#   tempenv       an assignment prefix on a function call
#   special       an assignment prefix on a special built-in (the null command)
#   leak          a local with no value, shadowing an exported global, seen by a child
# Every mode prints one line of key=value words computed from what the shell did.
# A name that is unset prints as UNSET.
# ksh93 has no "local", so its functions use the "function NAME" form with "typeset", which is local there.

mode=${1-}

# define_fns: define the functions each mode needs, in the dialect of the shell under test.
define_fns() {
  case ${KSH_VERSION-} in
    *93*)
      eval '
        function f_dynamic { typeset x=f-local; g_dynamic; echo "g-sees=$seen f-after=$x"; }
        function f_bare { typeset y; echo "inner=${y-UNSET}"; }
        function f_unset { typeset x=floc; c_unset; echo "f-after=${x-UNSET}"; }
        function f_same { typeset v=1; unset v; v=2; echo "in=$v"; }
        function f_leak { typeset X; c=$(printenv X) || c=NONE; echo "shell=${X-UNSET} child=$c"; }
      '
      ;;
    *)
      f_dynamic() {
        local x=f-local
        g_dynamic
        echo "g-sees=$seen f-after=$x"
      }
      f_bare() {
        local y
        echo "inner=${y-UNSET}"
      }
      f_unset() {
        local x=floc
        c_unset
        echo "f-after=${x-UNSET}"
      }
      f_same() {
        local v=1
        unset v
        v=2
        echo "in=$v"
      }
      f_leak() {
        local X
        c=$(printenv X) || c=NONE
        echo "shell=${X-UNSET} child=$c"
      }
      ;;
  esac
  g_dynamic() {
    seen=${x-UNSET}
    x=changed-by-g
  }
  c_unset() {
    unset x
  }
  te() {
    inside=$T
    T=inner
  }
}

define_fns

case $mode in
  dynamic)
    x=global
    f_dynamic
    echo "global-after=$x"
    ;;
  bare-local)
    y=outer
    f_bare
    echo "global-after=$y"
    ;;
  unset-callee)
    x=glob2
    f_unset
    echo "global=${x-UNSET}"
    ;;
  unset-same)
    f_same
    echo "out=${v-UNSET}"
    ;;
  tempenv)
    T=orig
    T=temp te
    echo "inside=$inside after=$T"
    ;;
  special)
    unset Q
    Q=1 :
    echo "Q=${Q-UNSET}"
    ;;
  leak)
    X=global-exported
    export X
    f_leak
    ;;
  *)
    echo "usage: scope_probe.sh dynamic|bare-local|unset-callee|unset-same|tempenv|special|leak" >&2
    exit 2
    ;;
esac
