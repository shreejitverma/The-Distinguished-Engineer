#!/bin/sh
# sh-features: which bash-isms does the shell running this script accept?
# Each answer is computed by evaluating the construct in a subshell of the running shell,
# so the output describes whatever interpreter runs "#!/bin/sh" on the instance.
# Prints one line of name=yes|no pairs that is safe to eval.

yn() {
  if (eval "$1") >/dev/null 2>&1; then
    printf yes
  else
    printf no
  fi
}

pipefail=$(yn 'set -o pipefail')
squote=$(yn "test \"\$(printf %s \$'a')\" = a")
herestring=$(yn 'cat <<<x')
dbracket=$(yn '[[ a = a ]]')
# shellcheck disable=SC2016 # the expansion belongs to the evaluated code
brace=$(yn 'test "$(echo {a,b})" = "a b"')
printf 'pipefail=%s squote=%s herestring=%s dbracket=%s brace=%s\n' \
  "$pipefail" "$squote" "$herestring" "$dbracket" "$brace"
