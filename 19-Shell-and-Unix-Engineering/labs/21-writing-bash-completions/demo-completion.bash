# shellcheck shell=bash
# demo-completion.bash: a completion for the toy command `demo`, written for bash 3.2 and later.
#
#   demo SUBCOMMAND [--verbose] [--version] [--help] [--format FMT] [--output=FILE]
#   SUBCOMMAND is build, test or deploy; FMT is json, yaml or text.
#
# Source this file from an interactive shell; it only defines a function and one `complete`.

# _demo_files PREFIX: fill COMPREPLY with the file names that start with PREFIX, one per line,
# so that a name containing a space stays one candidate.
_demo_files() {
  local list line
  COMPREPLY=()
  list=$(compgen -f -- "$1") || return 0
  while IFS= read -r line; do
    COMPREPLY+=("$line")
  done <<<"$list"
}

# _demo CMD CUR PREV: the arguments bash passes to a completion function are the command name,
# the text of the word before the cursor, and the word before that one.
_demo() {
  local cur=$2 prev=$3 prev2=''
  ((COMP_CWORD > 1)) && prev2=${COMP_WORDS[COMP_CWORD - 2]}
  COMPREPLY=()

  # `=` is in COMP_WORDBREAKS, so `--output=fo` arrives as three words: --output, =, fo.
  if [[ $prev == = && $prev2 == --output ]]; then
    _demo_files "$cur"
    type compopt >/dev/null 2>&1 && compopt -o filenames
    return 0
  fi
  if [[ $cur == = && $prev == --output ]]; then
    _demo_files ''
    type compopt >/dev/null 2>&1 && compopt -o filenames
    return 0
  fi
  if [[ $prev == --format ]]; then
    # shellcheck disable=SC2207 # the words are fixed literals without spaces or glob characters
    COMPREPLY=($(compgen -W 'json yaml text' -- "$cur"))
    return 0
  fi
  if [[ $cur == -* ]]; then
    # shellcheck disable=SC2207 # the words are fixed literals without spaces or glob characters
    COMPREPLY=($(compgen -W '--verbose --version --help --format --output=' -- "$cur"))
    # A lone `--output=` must not get a trailing space: the value is typed next.
    if ((${#COMPREPLY[@]} == 1)) && [[ ${COMPREPLY[0]} == *= ]]; then
      type compopt >/dev/null 2>&1 && compopt -o nospace
    fi
    return 0
  fi
  if ((COMP_CWORD == 1)); then
    # shellcheck disable=SC2207 # the words are fixed literals without spaces or glob characters
    COMPREPLY=($(compgen -W 'build test deploy' -- "$cur"))
  fi
  return 0
}

complete -F _demo demo
