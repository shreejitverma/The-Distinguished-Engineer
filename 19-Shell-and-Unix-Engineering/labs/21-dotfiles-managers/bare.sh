#!/bin/sh
# bare.sh: probe the git mechanics that bare-repository dotfile managers (the Atlassian recipe, yadm) rely on.
# Usage: bare.sh modes|discover|workflow|worktree DIR
#   DIR  an existing scratch directory; every file the probe creates lives below it, and HOME points into it.
#   modes     which permission bits git keeps (index modes, then checkouts under two umasks).
#   discover  which directories git treats as inside a repository: a bare repo versus `git init` in HOME.
#   workflow  the Atlassian recipe: untracked noise, showUntrackedFiles, and a checkout that hits existing files.
#   worktree  the yadm recipe: core.bare=false and core.worktree make --work-tree unnecessary.
# Every line is "key value..."; the tests compare them exactly.
set -u
LC_ALL=C
export LC_ALL

die() {
  printf 'bare: %s\n' "$1" >&2
  exit 2
}

[ "$#" -eq 2 ] || die 'usage: bare.sh modes|discover|workflow|worktree DIR'
command -v git >/dev/null 2>&1 || die 'git is required'
mode=$1
root=$(cd "$2" && pwd -P) || die "cannot enter $2"

# Isolate git from the real account: its own HOME, no system config, fixed identity.
HOME=$root/home
GIT_CONFIG_NOSYSTEM=1
GIT_CONFIG_GLOBAL=/dev/null
GIT_AUTHOR_NAME=lab
GIT_AUTHOR_EMAIL=lab@example.invalid
GIT_COMMITTER_NAME=lab
GIT_COMMITTER_EMAIL=lab@example.invalid
export HOME GIT_CONFIG_NOSYSTEM GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
unset GIT_DIR GIT_WORK_TREE GIT_CEILING_DIRECTORIES
mkdir -p "$HOME"

g() {
  git -c init.defaultBranch=main "$@"
}

# perms PATH: the ten-character permission string of PATH from `ls -ld`.
perms() {
  p_long=$(ls -ld "$1")
  p_str=${p_long%% *}
  printf '%s' "${p_str%"${p_str#??????????}"}"
}

# count_untracked: how many "??" lines `git status --porcelain` prints through the function cfg.
count_untracked() {
  cfg status --porcelain | awk '/^\?\?/ { n++ } END { print n + 0 }'
}

case $mode in
  modes)
    repo=$root/repo
    g init -q "$repo" || die 'git init failed'
    (
      cd "$repo" || exit 1
      printf 'secret\n' >secret
      chmod 600 secret
      printf 'tool\n' >tool
      chmod 755 tool
      ln -s secret lnk
      g add secret tool lnk
      g commit -q -m modes
      # shellcheck disable=SC2034 # the object name and stage fields are read only to skip them
      g ls-files -s | while read -r imode isha istage ipath; do
        printf 'index %s %s\n' "$ipath" "$imode"
      done
      secret_perms=$(perms secret)
      printf 'worktree secret %s\n' "$secret_perms"
    )
    for um in 022 077; do
      (
        umask "$um"
        g clone -q "$repo" "$root/clone$um"
      ) || die 'git clone failed'
      for f in secret tool; do
        clone_perms=$(perms "$root/clone$um/$f")
        printf 'clone%s %s %s\n' "$um" "$f" "$clone_perms"
      done
    done
    ;;
  discover)
    mkdir -p "$HOME/project"
    home_real=$(cd "$HOME" && pwd -P)
    probe() { # probe LABEL: print whether git finds a repository from $HOME/project
      if top=$(cd "$HOME/project" && g rev-parse --show-toplevel 2>/dev/null); then
        if [ "$top" = "$home_real" ]; then
          printf '%s found-at-home\n' "$1"
        else
          printf '%s found-elsewhere\n' "$1"
        fi
      else
        printf '%s none\n' "$1"
      fi
    }
    # Stop the upward search at the scratch root so an enclosing checkout cannot change the answer.
    GIT_CEILING_DIRECTORIES=$root
    export GIT_CEILING_DIRECTORIES
    g init -q --bare "$HOME/.cfg"
    probe bare
    g init -q "$HOME"
    probe naive
    GIT_CEILING_DIRECTORIES=$HOME
    probe naive-with-ceiling
    ;;
  workflow)
    cfg() {
      git -c init.defaultBranch=main --git-dir="$home1/.cfg" --work-tree="$home1" "$@"
    }
    home1=$root/home1
    mkdir -p "$home1/.config/app" "$home1/Downloads"
    printf 'set number\n' >"$home1/.vimrc"
    printf 'key=1\n' >"$home1/.config/app/conf"
    printf 'noise\n' >"$home1/Downloads/big.iso"
    g init -q --bare "$home1/.cfg"
    cfg add .vimrc .config/app/conf
    cfg commit -q -m init
    n_before=$(count_untracked)
    printf 'untracked-before %s\n' "$n_before"
    cfg config --local status.showUntrackedFiles no
    n_after=$(count_untracked)
    printf 'untracked-after %s\n' "$n_after"
    tracked=$(cfg ls-files | sort | tr '\n' ' ')
    printf 'tracked %s\n' "$tracked"
    # A second machine already has its own .vimrc.
    home2=$root/home2
    mkdir -p "$home2"
    printf 'local settings\n' >"$home2/.vimrc"
    g clone -q --bare "$home1/.cfg" "$home2/.cfg"
    cfg2() {
      git --git-dir="$home2/.cfg" --work-tree="$home2" "$@"
    }
    if cfg2 checkout >"$root/checkout.out" 2>&1; then rc=0; else rc=$?; fi
    printf 'checkout-rc %s\n' "$rc"
    printf 'checkout-message %s\n' "$(grep -c 'would be overwritten by checkout' "$root/checkout.out" || true)"
    vimrc=$(cat "$home2/.vimrc")
    printf 'vimrc-after-refusal %s\n' "$vimrc"
    cfg2 checkout -f >/dev/null 2>&1 || die 'forced checkout failed'
    vimrc=$(cat "$home2/.vimrc")
    printf 'vimrc-after-force %s\n' "$vimrc"
    ;;
  worktree)
    home1=$root/home1
    mkdir -p "$home1"
    printf 'x\n' >"$home1/.profile"
    g init -q --bare "$home1/.cfg"
    cd "$root" || die 'cannot enter the scratch root'
    if git --git-dir="$home1/.cfg" status >/dev/null 2>&1; then rc=0; else rc=$?; fi
    printf 'bare-without-worktree-rc %s\n' "$rc"
    git --git-dir="$home1/.cfg" config core.bare false
    git --git-dir="$home1/.cfg" config core.worktree "$home1"
    git --git-dir="$home1/.cfg" config status.showUntrackedFiles no
    git --git-dir="$home1/.cfg" add "$home1/.profile"
    staged=$(git --git-dir="$home1/.cfg" status --short | tr -d ' ')
    printf 'worktree-staged %s\n' "$staged"
    ;;
  *) die 'unknown mode' ;;
esac
