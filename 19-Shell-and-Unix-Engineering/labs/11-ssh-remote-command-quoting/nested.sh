#!/bin/sh
# nested: reach showargs.sh through two fakessh hops. Each hop is a shell that strips one level of
# quotes, so a command that must survive two hops needs two levels. Prints two lines:
#   once:  <showargs output with the command quoted for one shell only>
#   twice: <showargs output with the command quoted for both shells>
# Usage: nested.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=sq.sh
. "$here/sq.sh"
fakessh=$here/fakessh.sh
showargs=$here/showargs.sh
once=$("$fakessh" hop1 "$(sq_cmd "$fakessh" hop2 "$showargs" 'a b' c)" </dev/null)
printf 'once: %s\n' "$once"
inner=$(sq_cmd "$showargs" 'a b' c)
twice=$("$fakessh" hop1 "$(sq_cmd "$fakessh" hop2 "$inner")" </dev/null)
printf 'twice: %s\n' "$twice"
