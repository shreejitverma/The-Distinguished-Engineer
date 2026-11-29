# A bash-style completion function, loaded into zsh through bashcompinit.
# COMPREPLY is how bash returns candidates; the function reports what zsh gave it.
_labbash() {
  printf 'BASH COMP_CWORD=%s COMP_WORDS=%s cur=%s\n' "$COMP_CWORD" "${COMP_WORDS[*]}" "${COMP_WORDS[COMP_CWORD]}" >>"$LABOUT"
  COMPREPLY=($(compgen -W 'one two three' -- "${COMP_WORDS[COMP_CWORD]}"))
}
complete -F _labbash labbash
