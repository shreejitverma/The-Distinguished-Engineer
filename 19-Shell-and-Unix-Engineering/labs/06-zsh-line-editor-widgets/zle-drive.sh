#!/bin/sh
# zle-drive.sh SCENARIO: run one ZLE scenario in the zsh named by ZLE_LAB_ZSH (default: zsh).
# The interactive editor needs a pseudo-terminal, which zle-session.zsh makes with zsh/zpty,
# so this wrapper only locates zsh and passes ZLE_LAB_TMP through.
set -eu
here=$(dirname -- "$0")
zsh_bin=${ZLE_LAB_ZSH:-zsh}
if ! command -v "$zsh_bin" >/dev/null 2>&1; then
  echo "zle-drive.sh: no $zsh_bin on PATH" >&2
  exit 127
fi
exec "$zsh_bin" -f "$here/zle-session.zsh" "$@"
