#!/usr/bin/env bats
# Tests for the Dotfiles Managers lab: a symlink farm (farm.sh), a copy-based applier (apply.sh),
# the git mechanics behind bare-repository managers (bare.sh), the wrapper-function trap (wrapper.sh),
# and the system-call level behavior of replacing a symlink (swap.c).

setup() {
  load ../lib/lab
  LABDIR=$BATS_TEST_DIRNAME
  FARM=$LABDIR/farm.sh
  APPLY=$LABDIR/apply.sh
  BARE=$LABDIR/bare.sh
  WRAPPER=$LABDIR/wrapper.sh
  SHOWARGS=$LABDIR/../common/showargs.sh
  W=$BATS_TEST_TMPDIR
  H=$W/home
}

# perms PATH: print the ten-character permission string of PATH.
perms() {
  local long
  # shellcheck disable=SC2012 # ls -l is the portable way to read permission bits; POSIX has no stat utility
  long=$(ls -ld "$1")
  printf '%s' "${long:0:10}"
}

# inode PATH: print the inode number of PATH.
inode() {
  local line
  # shellcheck disable=SC2012 # ls -i is the portable way to read an inode number
  line=$(ls -i "$1")
  printf '%s' "${line%% *}"
}

# link_is PATH TEXT: succeed when PATH is a symlink whose text is exactly TEXT.
link_is() {
  local got
  got=$(readlink "$1")
  [ "$got" = "$2" ]
}

# content_is PATH TEXT: succeed when the file at PATH holds TEXT (trailing newlines are ignored).
content_is() {
  local got
  got=$(cat "$1")
  [ "$got" = "$2" ]
}

# perms_are PATH STRING: succeed when the permission string of PATH is STRING.
perms_are() {
  local got
  got=$(perms "$1")
  [ "$got" = "$2" ]
}

# make_packages: a stow directory ~/dotfiles with packages vim and git.
make_packages() {
  mkdir -p "$H/dotfiles/vim/.config/vim" "$H/dotfiles/git"
  printf 'set number\n' >"$H/dotfiles/vim/.vimrc"
  printf 'syntax on\n' >"$H/dotfiles/vim/.config/vim/vimrc"
  printf '[user]\n' >"$H/dotfiles/git/.gitconfig"
}

# make_source: a chezmoi-style source directory with attribute-encoded names.
make_source() {
  S=$W/src
  STATE=$W/state
  mkdir -p "$S/dot_config/app" "$S/private_dot_ssh" "$S/.git"
  printf 'set number\n' >"$S/dot_vimrc"
  printf '#!/bin/sh\n' >"$S/executable_dot_tool"
  printf 'Host *\n' >"$S/private_dot_ssh/private_config"
  printf 'key=1\n' >"$S/dot_config/app/conf"
  printf 'ref: refs/heads/main\n' >"$S/.git/HEAD"
  printf 'ignored\n' >"$S/.hidden"
  mkdir -p "$H"
}

# --- farm.sh: the symlink-farm model (GNU Stow) -------------------------------------------------

@test "farm: links are relative, one ../ per directory level, and resolve to the package" {
  make_packages
  run_lab "$FARM" "$H/dotfiles" "$H" vim git
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "LINK .config/vim/vimrc" ]
  [ "${lines[1]}" = "LINK .vimrc" ]
  [ "${lines[2]}" = "LINK .gitconfig" ]
  link_is "$H/.config/vim/vimrc" "../../dotfiles/vim/.config/vim/vimrc"
  link_is "$H/.vimrc" "dotfiles/vim/.vimrc"
  content_is "$H/.config/vim/vimrc" "syntax on"
  [ -d "$H/.config/vim" ]
  [ ! -L "$H/.config" ]
  [ ! -L "$H/.config/vim" ]
}

@test "farm: a second run is a no-op that reports SKIP for every entry" {
  make_packages
  run_lab "$FARM" "$H/dotfiles" "$H" vim git
  [ "$status" -eq 0 ]
  run_lab "$FARM" "$H/dotfiles" "$H" vim git
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "SKIP .config/vim/vimrc" ]
  [ "${lines[1]}" = "SKIP .vimrc" ]
  [ "${lines[2]}" = "SKIP .gitconfig" ]
}

@test "farm: one conflict stops the whole run before any link is made" {
  make_packages
  printf 'mine\n' >"$H/.gitconfig"
  run_lab "$FARM" "$H/dotfiles" "$H" vim git
  [ "$status" -eq 1 ]
  [[ "$output" == *"CONFLICT .gitconfig: a regular file is in the way"* ]]
  [[ "$output" == *"farm: 1 conflict(s), nothing was changed"* ]]
  [ ! -e "$H/.vimrc" ]
  [ ! -L "$H/.vimrc" ]
  [ ! -e "$H/.config" ]
  content_is "$H/.gitconfig" "mine"
}

@test "farm: -a adopts the existing file into the package and overwrites the repository copy" {
  make_packages
  printf 'mine\n' >"$H/.gitconfig"
  run_lab "$FARM" -a "$H/dotfiles" "$H" git
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "ADOPT .gitconfig" ]
  link_is "$H/.gitconfig" "dotfiles/git/.gitconfig"
  content_is "$H/dotfiles/git/.gitconfig" "mine"
}

@test "farm: a symlink it does not own, and one owned by another package, are conflicts" {
  make_packages
  mkdir -p "$H/dotfiles/vim2"
  printf 'other\n' >"$H/dotfiles/vim2/.vimrc"
  ln -s /elsewhere/vimrc "$H/.vimrc"
  run_lab "$FARM" "$H/dotfiles" "$H" vim
  [ "$status" -eq 1 ]
  [[ "$output" == *"CONFLICT .vimrc: existing symlink is not owned (/elsewhere/vimrc)"* ]]
  rm "$H/.vimrc"
  run_lab "$FARM" "$H/dotfiles" "$H" vim
  [ "$status" -eq 0 ]
  run_lab "$FARM" "$H/dotfiles" "$H" vim2
  [ "$status" -eq 1 ]
  [[ "$output" == *"CONFLICT .vimrc: owned by another package (dotfiles/vim/.vimrc)"* ]]
}

@test "farm: an ancestor that is already a directory symlink is a conflict, and nothing lands in the target" {
  make_packages
  mkdir -p "$H/dotfiles/extra/.config/other"
  printf 'x\n' >"$H/dotfiles/extra/.config/other/x"
  ln -s dotfiles/vim/.config "$H/.config"
  run_lab "$FARM" "$H/dotfiles" "$H" extra
  [ "$status" -eq 1 ]
  [[ "$output" == *"CONFLICT .config/other/x: ancestor .config is a symlink"* ]]
  [ ! -e "$H/dotfiles/vim/.config/other" ]
}

@test "a write through a folded directory symlink lands inside the package (the tree-folding hazard)" {
  make_packages
  ln -s dotfiles/vim/.config "$H/.config"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'printf "cache\n" >"$1/.config/vim/cache.db"' sh "$H"
  [ "$status" -eq 0 ]
  content_is "$H/dotfiles/vim/.config/vim/cache.db" "cache"
}

@test "farm: -D removes only its own links and leaves a file the user put there" {
  make_packages
  run_lab "$FARM" "$H/dotfiles" "$H" vim
  [ "$status" -eq 0 ]
  rm "$H/.vimrc"
  printf 'replaced by hand\n' >"$H/.vimrc"
  run_lab "$FARM" -D "$H/dotfiles" "$H" vim
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "UNLINK .config/vim/vimrc" ]
  [ "${lines[1]}" = "FOREIGN .vimrc" ]
  [ ! -e "$H/.config/vim/vimrc" ]
  [ ! -L "$H/.config/vim/vimrc" ]
  content_is "$H/.vimrc" "replaced by hand"
}

@test "farm: -n prints the plan and changes nothing" {
  make_packages
  run_lab "$FARM" -n "$H/dotfiles" "$H" vim
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "LINK .vimrc" ]
  [ ! -e "$H/.vimrc" ]
  [ ! -L "$H/.vimrc" ]
  [ ! -e "$H/.config" ]
}

@test "farm: a stow directory outside the target is refused with status 2" {
  make_packages
  mkdir -p "$W/elsewhere/vim"
  run_lab "$FARM" "$W/elsewhere" "$H" vim
  [ "$status" -eq 2 ]
  [[ "$output" == *"the stow dir must be below the target"* ]]
}

# --- apply.sh: the copy-based model (chezmoi) ---------------------------------------------------

@test "apply: attribute prefixes decode to a target name, a mode, and a kind, in the documented order" {
  run_lab "$APPLY" decode file dot_vimrc
  [ "$output" = ".vimrc 644 file" ]
  run_lab "$APPLY" decode file executable_dot_tool
  [ "$output" = ".tool 755 file" ]
  run_lab "$APPLY" decode file private_dot_netrc
  [ "$output" = ".netrc 600 file" ]
  run_lab "$APPLY" decode file private_executable_run
  [ "$output" = "run 700 file" ]
  run_lab "$APPLY" decode file symlink_dot_lnk
  [ "$output" = ".lnk 644 symlink" ]
  run_lab "$APPLY" decode dir private_dot_ssh
  [ "$output" = ".ssh 700 dir" ]
  run_lab "$APPLY" decode dir dot_config
  [ "$output" = ".config 755 dir" ]
  # dot_ must come last: dot_private_x is the name .private_x, not a private file named .x.
  run_lab "$APPLY" decode file dot_private_x
  [ "$output" = ".private_x 644 file" ]
  # executable_ before private_ is the wrong order, so private_ stays part of the name.
  run_lab "$APPLY" decode file executable_private_x
  [ "$output" = "private_x 755 file" ]
}

@test "apply: modes come from the attributes, whatever the umask is" {
  make_source
  umask 077
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  perms_are "$H/.vimrc" "-rw-r--r--"
  perms_are "$H/.tool" "-rwxr-xr-x"
  perms_are "$H/.ssh" "drwx------"
  perms_are "$H/.ssh/config" "-rw-------"
  perms_are "$H/.config" "drwxr-xr-x"
  content_is "$H/.config/app/conf" "key=1"
  umask 022
  rm -rf "$H" "$STATE"
  mkdir -p "$H"
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  perms_are "$H/.vimrc" "-rw-r--r--"
  perms_are "$H/.ssh/config" "-rw-------"
}

@test "apply: names that start with a dot are ignored, and no temp file is left behind" {
  make_source
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  [ ! -e "$H/.git" ]
  [ ! -e "$H/.hidden" ]
  listing=$(ls -A "$H")
  [[ "$listing" != *.apply.* ]]
}

@test "apply: a second run changes nothing and keeps every inode" {
  make_source
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]} - 1]}" = "changed=7 drift=0" ]
  before=$(inode "$H/.vimrc")
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]} - 1]}" = "changed=0 drift=0" ]
  [[ "$output" == *"OK .vimrc"* ]]
  after=$(inode "$H/.vimrc")
  [ "$after" = "$before" ]
}

@test "apply: an update is a rename over the old file, so a hard link keeps the old content" {
  make_source
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  ln "$H/.vimrc" "$W/hold"
  printf 'set nonumber\n' >"$S/dot_vimrc"
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  [[ "$output" == *"WRITE .vimrc 644"* ]]
  content_is "$H/.vimrc" "set nonumber"
  content_is "$W/hold" "set number"
  new_inode=$(inode "$H/.vimrc")
  old_inode=$(inode "$W/hold")
  [ "$new_inode" != "$old_inode" ]
}

@test "apply: a target edited by hand is DRIFT, kept across runs, and overwritten only with -f" {
  make_source
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  printf 'my local edit\n' >"$H/.vimrc"
  printf 'set nonumber\n' >"$S/dot_vimrc"
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 1 ]
  [[ "$output" == *"DRIFT .vimrc"* ]]
  content_is "$H/.vimrc" "my local edit"
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 1 ]
  [[ "$output" == *"DRIFT .vimrc"* ]]
  content_is "$H/.vimrc" "my local edit"
  run_lab "$APPLY" -f -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  [[ "$output" == *"WRITE .vimrc 644"* ]]
  content_is "$H/.vimrc" "set nonumber"
}

@test "apply: a pre-existing file that was never written by apply is DRIFT, not overwritten" {
  make_source
  printf 'old machine\n' >"$H/.vimrc"
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 1 ]
  [[ "$output" == *"DRIFT .vimrc"* ]]
  content_is "$H/.vimrc" "old machine"
  [ -f "$H/.tool" ]
}

@test "apply: a symlink_ entry creates a link from its content and is idempotent" {
  make_source
  printf 'dotfiles/target-text\n' >"$S/symlink_dot_lnk"
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  [[ "$output" == *"LINK .lnk"* ]]
  link_is "$H/.lnk" "dotfiles/target-text"
  run_lab "$APPLY" -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK .lnk"* ]]
}

@test "apply: -n lists the actions and writes neither a target nor the state file" {
  make_source
  run_lab "$APPLY" -n -s "$STATE" "$S" "$H"
  [ "$status" -eq 0 ]
  [[ "$output" == *"WRITE .vimrc 644"* ]]
  [ ! -e "$H/.vimrc" ]
  [ ! -s "$STATE" ]
}

# --- bare.sh: the git mechanics of bare-repository managers --------------------------------------

@test "git keeps only 644, 755, and the symlink bit, so a private mode does not survive a clone" {
  mkdir -p "$W/g"
  run_lab "$BARE" modes "$W/g"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "index lnk 120000" ]
  [ "${lines[1]}" = "index secret 100644" ]
  [ "${lines[2]}" = "index tool 100755" ]
  [ "${lines[3]}" = "worktree secret -rw-------" ]
  [ "${lines[4]}" = "clone022 secret -rw-r--r--" ]
  [ "${lines[5]}" = "clone022 tool -rwxr-xr-x" ]
  [ "${lines[6]}" = "clone077 secret -rw-------" ]
  [ "${lines[7]}" = "clone077 tool -rwx------" ]
}

@test "a bare repository is invisible to git in HOME, but git init in HOME makes every subdirectory a repository" {
  mkdir -p "$W/g"
  run_lab "$BARE" discover "$W/g"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "bare none" ]
  [ "${lines[1]}" = "naive found-at-home" ]
  [ "${lines[2]}" = "naive-with-ceiling none" ]
}

@test "the Atlassian recipe: untracked noise, showUntrackedFiles, and a checkout that refuses to clobber" {
  mkdir -p "$W/g"
  run_lab "$BARE" workflow "$W/g"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "untracked-before 2" ]
  [ "${lines[1]}" = "untracked-after 0" ]
  [ "${lines[2]}" = "tracked .config/app/conf .vimrc " ]
  [ "${lines[3]}" = "checkout-rc 1" ]
  [ "${lines[4]}" = "checkout-message 1" ]
  [ "${lines[5]}" = "vimrc-after-refusal local settings" ]
  [ "${lines[6]}" = "vimrc-after-force set number" ]
}

@test "the yadm recipe: core.worktree replaces --work-tree, and a plain bare repository refuses status" {
  mkdir -p "$W/g"
  run_lab "$BARE" worktree "$W/g"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "bare-without-worktree-rc 128" ]
  [ "${lines[1]}" = "worktree-staged A.profile" ]
}

# --- wrapper.sh: the unquoted $@ trap -----------------------------------------------------------

@test "a wrapper that forwards with a quoted at-sign keeps a two-word commit message in every shell" {
  run_lab "$WRAPPER" "$SHOWARGS" good commit -m 'two words'
  [ "$status" -eq 0 ]
  [ "$output" = "5 args: <--git-dir=/home/u/.cfg> <--work-tree=/home/u> <commit> <-m> <two words>" ]
}

@test "a wrapper that forwards with an unquoted at-sign re-splits the message everywhere except native zsh" {
  run_lab "$WRAPPER" "$SHOWARGS" bad commit -m 'two words'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh-sh | dash | ksh93 | mksh | yash | posh | busybox)
      [ "$output" = "6 args: <--git-dir=/home/u/.cfg> <--work-tree=/home/u> <commit> <-m> <two> <words>" ]
      ;;
    zsh) [ "$output" = "5 args: <--git-dir=/home/u/.cfg> <--work-tree=/home/u> <commit> <-m> <two words>" ] ;;
    *) false ;;
  esac
}

@test "an unquoted at-sign also globs, so a literal star becomes file names except in native zsh" {
  mkdir -p "$W/cwd"
  : >"$W/cwd/a.txt"
  : >"$W/cwd/b.txt"
  cd "$W/cwd"
  run_lab "$WRAPPER" "$SHOWARGS" bad commit -m '*'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh-sh | dash | ksh93 | mksh | yash | posh | busybox)
      [ "$output" = "6 args: <--git-dir=/home/u/.cfg> <--work-tree=/home/u> <commit> <-m> <a.txt> <b.txt>" ]
      ;;
    zsh) [ "$output" = "5 args: <--git-dir=/home/u/.cfg> <--work-tree=/home/u> <commit> <-m> <*>" ] ;;
    *) false ;;
  esac
}

# --- swap.c and ln, mv: replacing a symlink ------------------------------------------------------

build_swap() {
  "${CC:-cc}" -std=c99 -Wall -Wextra -Werror -o "$W/swap" "$LABDIR/swap.c"
}

@test "rename(2) replaces the symlink itself and leaves the directory it pointed to alone" {
  build_swap
  mkdir -p "$W/real"
  printf 'keep\n' >"$W/real/file"
  ln -s real "$W/link"
  ln -s other "$W/tmp"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" rename "$2" "$3"' sh "$W/swap" "$W/tmp" "$W/link"
  [ "$status" -eq 0 ]
  [ "$output" = "renamed" ]
  link_is "$W/link" "other"
  [ ! -L "$W/tmp" ]
  [ ! -e "$W/tmp" ]
  content_is "$W/real/file" "keep"
}

@test "mv onto a symlink to a directory moves into the directory instead of replacing the link" {
  mkdir -p "$W/real"
  ln -s real "$W/link"
  ln -s other "$W/tmp"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'mv "$1" "$2"' sh "$W/tmp" "$W/link"
  [ "$status" -eq 0 ]
  link_is "$W/link" "real"
  link_is "$W/real/tmp" "other"
}

@test "ln -sf onto a symlink to a directory descends into it, and ln -sfn replaces the link" {
  mkdir -p "$W/real"
  ln -s real "$W/link"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ln -sf new "$1/link"' sh "$W"
  [ "$status" -eq 0 ]
  link_is "$W/link" "real"
  [ -L "$W/real/new" ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ln -sfn other "$1/link"' sh "$W"
  [ "$status" -eq 0 ]
  link_is "$W/link" "other"
}

@test "swapping a link with rename(2) is never seen as missing by a concurrent reader" {
  build_swap
  mkdir -p "$W/d/a" "$W/d/b"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" race rename "$2" 20000' sh "$W/swap" "$W/d"
  [ "$status" -eq 0 ]
  [[ "$output" == "mode=rename swaps=20000 reads="*" missing=0 other=0" ]]
  reads=${output#*reads=}
  reads=${reads%% *}
  [ "$reads" -gt 0 ]
}

@test "the unlink-then-symlink swap runs and reports its (nondeterministic) gap count" {
  build_swap
  mkdir -p "$W/d/a" "$W/d/b"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" race unlink "$2" 20000' sh "$W/swap" "$W/d"
  [ "$status" -eq 0 ]
  [[ "$output" == "mode=unlink swaps=20000 reads="*" other=0" ]]
  reads=${output#*reads=}
  reads=${reads%% *}
  [ "$reads" -gt 0 ]
}

@test "a tool that saves by writing a temp file and renaming it detaches a symlinked config from the repository" {
  mkdir -p "$W/repo"
  printf 'original\n' >"$W/repo/vimrc"
  ln -s repo/vimrc "$W/vimrc"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'printf "edited\n" >"$1/vimrc.tmp" && mv "$1/vimrc.tmp" "$1/vimrc"' sh "$W"
  [ "$status" -eq 0 ]
  [ ! -L "$W/vimrc" ]
  content_is "$W/vimrc" "edited"
  content_is "$W/repo/vimrc" "original"
}

@test "mv does not create the destination's parent directories, so the recipe's nested backup move fails" {
  mkdir -p "$H/.config/app" "$H/.config-backup"
  printf 'top\n' >"$H/.vimrc"
  printf 'nested\n' >"$H/.config/app/conf"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'cd "$1" && mv .vimrc .config-backup/.vimrc' sh "$H"
  [ "$status" -eq 0 ]
  content_is "$H/.config-backup/.vimrc" "top"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'cd "$1" && mv .config/app/conf .config-backup/.config/app/conf' sh "$H"
  [ "$status" -ne 0 ]
  content_is "$H/.config/app/conf" "nested"
}
