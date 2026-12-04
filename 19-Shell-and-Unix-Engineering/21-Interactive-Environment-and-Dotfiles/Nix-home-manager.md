---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/files.nix"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/files/check-link-targets.sh"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/lib-bash/activation-init.sh"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/home-environment.nix"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/lib/file-type.nix"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/lib/shell.nix"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/lib/strings.nix"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/programs/zsh/default.nix"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/programs/bash.nix"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/home-manager/home-manager"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/home-manager/default.nix"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/lib/bash/home-manager.sh"
  - "https://nix-community.github.io/home-manager/internals/activation.html"
  - "https://nix-community.github.io/home-manager/faq/session-variables.html"
  - "https://nix-community.github.io/home-manager/faq/collision.html"
  - "https://nix.dev/manual/nix/latest/package-management/profiles.html"
  - "https://nix.dev/manual/nix/latest/package-management/garbage-collector-roots.html"
  - "https://nix.dev/manual/nix/latest/command-ref/nix-env/set.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ln.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/readlink.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/ln.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/force-link.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/readlink.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/NEWS"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/bin/ln/ln.c"
  - "https://zsh.sourceforge.io/Doc/Release/Files.html"
  - "https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/release.json"
  - "https://nix.dev/manual/nix/latest/store/store-path.html"
  - "https://github.com/nix-community/home-manager/commit/04ec113f8bab80fe476b69310a5a1b0a0e1da4a8"
  - "https://raw.githubusercontent.com/mirror/busybox/1_36_stable/coreutils/ln.c"
  - "https://raw.githubusercontent.com/mirror/busybox/1_36_stable/coreutils/readlink.c"
  - "https://raw.githubusercontent.com/mirror/busybox/1_36_stable/findutils/find.c"
  - "https://raw.githubusercontent.com/mirror/busybox/1_36_stable/findutils/xargs.c"
  - "https://github.com/uutils/coreutils/blob/7b68df046c0c5ec9dca6570f1f8ea490497b06d6/src/uu/ln/src/ln.rs"
  - "https://github.com/uutils/coreutils/blob/7b68df046c0c5ec9dca6570f1f8ea490497b06d6/src/uu/readlink/src/readlink.rs"
  - "https://github.com/uutils/coreutils/blob/7b68df046c0c5ec9dca6570f1f8ea490497b06d6/src/uucore/src/lib/features/fs.rs"
  - "https://github.com/uutils/findutils/blob/0172cc65ed2e51559757140d38c68fa2f36c88be/src/find/matchers/printf.rs"
  - "https://github.com/uutils/findutils/blob/0172cc65ed2e51559757140d38c68fa2f36c88be/src/find/matchers/mod.rs"
  - "https://github.com/uutils/findutils/blob/0172cc65ed2e51559757140d38c68fa2f36c88be/src/xargs/mod.rs"
  - "https://cgit.freebsd.org/src/plain/usr.bin/find/find.1"
  - "https://magicant.github.io/yash/doc/redir.html"
---

# Nix home-manager

> [!summary] Claim
> Home Manager is a build-then-link system: it builds an immutable generation in the Nix store and then runs a Bash activation script that swaps the symlinks in your home directory to point into it, so your dotfiles become read-only build outputs, a rollback is a symlink flip, and the shell startup files become generated code that you must be able to read.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

Everything below about Home Manager internals was read from the source at commit `5f5abf5e` (master, fetched 2026-11-28) and cross-checked against a generation deployed on a macOS host that was built from an older revision (`dfadbe51`, 2026-10-08), whose `files.nix` differs from master only by one added `lib.file.sourceStorePath` line.
"As of 2026-11" facts move: Home Manager has release branches `release-25.11` and `release-26.05` (`git ls-remote`, 2026-11-28) and its master reports version `26.11` (`release.json` at `5f5abf5e`: `"release": "26.11", "isReleaseBranch": false`).

## TL;DR

- Mechanism: `home-manager switch` builds an `activationPackage` (a store directory holding `activate`, `home-files`, `home-path`), records it as a Nix profile generation with `nix-env --profile ... --set`, then runs `activate`, which checks for collisions, deletes links that the new generation drops, and links the new files; `~/.zshrc` ends up as a symlink to `/nix/store/<hash>-home-manager-files/.zshrc`, which is itself a symlink to a store file.
- Rule: treat every managed file as a build output, edit the Nix source and switch, and use `mkOutOfStoreSymlink` with an absolute path for the few files you want to edit live; read the generated `.zshenv`, `.zprofile`, `.zshrc`, `.profile` once so you know what runs where.
- Trap: a pre-existing regular file at a managed path aborts the whole switch before anything is written, `home.sessionVariables` values are pasted into `export NAME="VALUE"` and so are shell code, and the exported once-guard `__HM_SESS_VARS_SOURCED` makes already-running terminals ignore later variable changes.
- Portability: the activation script is Bash by design (`declare -A`, `[[ -v ]]`, `< <(...)`, `readlink -z`, `ln -t`) and runs with nixpkgs coreutils first on `PATH`, so macOS `/bin/bash` 3.2 and BSD `readlink`/`ln` are irrelevant to it, but anything you copy out of it into a portable script is not portable; the generated `hm-session-vars.sh` is deliberately Bourne-compatible.
- When not to use it: on machines where you cannot install Nix, for configuration you iterate on many times an hour without an out-of-store link, or when a team needs plain editable files; see [[Dotfiles-Managers]] for chezmoi and stow.

## Mental model

```mermaid
flowchart LR
  CFG["flake.nix + modules<br/>home.file, programs.zsh"] -->|"nix build<br/>...activationPackage"| GEN["store: H-home-manager-generation<br/>activate, home-files, home-path"]
  GEN --> HF["home-files<br/>symlink farm of leaf files"]
  GEN --> HP["home-path<br/>buildEnv of home.packages"]
  GEN -->|"nix-env --profile P --set"| PROF["profile P<br/>home-manager-N-link"]
  GEN -->|"activate --driver-version 1"| ACT["checkLinkTargets<br/>cleanOldGen then linkNewGen"]
  ACT -->|"ln -sfn"| HOME["~/.zshrc -> store/H-home-manager-files/.zshrc"]
  HOME -->|"shell startup"| SH["zsh reads .zshenv, .zprofile, .zshrc<br/>bash reads .bash_profile, .profile, .bashrc"]
  PROF -->|"--rollback, then activate"| ACT
```

Evaluation turns your module options into a store directory, the generation, which contains a symlink farm (`home-files`) of every managed leaf file plus the `activate` script; the CLI pins that directory as a profile generation (so `--rollback` is a symlink retarget) and as a garbage-collector root, then runs `activate`, whose only job on the file side is to make `$HOME` links agree with `home-files`: it first checks for collisions and writes nothing, then removes links that only the old generation owned, then creates or retargets the new ones.
The shell sees none of this machinery; it only sees ordinary startup files that happen to be symlinks into the store, which is why the interesting shell questions are what those generated files contain and in which order the shell reads them.

## How it works

### The generation: a symlink farm in the store

A Home Manager configuration is a NixOS-style module system evaluation, and every managed file is an entry of `home.file`; the options of an entry are `target`, `text`, `source`, `executable`, `recursive`, `ignorelinks`, `onChange` and `force` (`modules/lib/file-type.nix`).
When you give `text`, the module writes it with `pkgs.writeTextFile` under the store name `hm_` plus a sanitized form of the attribute name (`storeFileName` in `modules/lib/strings.nix` keeps only `+ . _ ? =` and alphanumerics, so the `-` is dropped to avoid a `-` followed by a digit being read as a version).
That is why a zsh module that declares `home.file."./.zshrc"` yields a store file named `hm_..zshrc`: on the macOS host used for this note the chain is `~/.zshrc` -> `/nix/store/<hash>-home-manager-files/.zshrc` -> `/nix/store/<hash>-hm_..zshrc` (measured 2026-11-28; the `./` prefix is an inference from `dotDirRel` being `.` in `modules/programs/zsh/default.nix`).

`modules/files.nix` builds `home-files` as a `runCommandLocal "home-manager-files"` whose script calls `insertFile` once per entry, with these rules:

- Entries are sorted by target path length so a directory entry sorts before files inside it; the source comment says a file placed inside a directory that is symlinked as a whole is an error (it would modify the source directory), while a file placed inside a `recursive` directory overrides the overlapping one.
- A duplicate target is an evaluation-time assertion (`Conflicting managed target files`).
- A file is symlinked when its execute bit already matches what the entry wants (`executable = null` means inherit); otherwise it is copied and `chmod`ed, so a `+x` request on a non-executable source costs a copy instead of a link.
- `recursive = true` on a directory runs `lndir -silent` to produce a real directory tree whose leaves are symlinks; without it the target is one symlink to the source directory.
- The target is canonicalized with `realpath -m` and must stay inside the output directory, or the build fails with `Error installing file '...' outside $HOME`.

The generation itself (`home-manager-generation` in `modules/home-environment.nix`) is a small directory: `activate` (the script, copied from a `pkgs.writeShellScript`), `bin/home-manager-generation`, `home-files`, `home-path` (a `buildEnv` of `home.packages`, including a package that carries `hm-session-vars.sh`), `hm-version`, `gen-version` (the number `1`), `extra-dependencies`, `putter.json`.
Files in it are world-readable and owned by root (`-r--r--r--` and `-r-xr-xr-x`, measured on the macOS host), which matters for secrets (see Security).

### The profile, the GC root and rollback

The CLI (`home-manager/home-manager`, function `doSwitch`) runs under `set -euo pipefail` and does, for a flake configuration:

1. `nix build "$FLAKE_CONFIG_URI.activationPackage" --out-link "$WORK_DIR/generation"`; the out-link is a GC root, so a garbage collection cannot remove the generation while it is activating (the source comment says exactly this).
2. `nix-env --profile "$HM_PROFILE_DIR/home-manager" --set "$generation"` for a `switch`; the Nix manual defines `--set` as making the current generation of a profile contain exactly the given derivation.
3. `"$generation/activate" --driver-version 1`, which tells the script not to touch the profile itself (`hmDriverVersion`, accepted values 0 and 1 in `activate`).
4. News presentation.

`--rollback` is `nix-env --profile ... --rollback` followed by the activation script of the generation the profile now points to.
The Nix manual describes why this is cheap: a profile is a symlink to `NAME-N-link`, each of which links to a store path, and moving the profile symlink is atomic on Unix.
Reproduced here with two empty-ish derivations and a throwaway profile directory (Nix 2.34.7 via Determinate Nix 3.21.1, run by hand on 2026-11-28, not part of the lab):

```text
$ nix-env --profile P/home-manager --set /nix/store/nv2y...-gen-a
$ nix-env --profile P/home-manager --set /nix/store/k8nd...-gen-b
$ ls -l P
home-manager -> home-manager-2-link
home-manager-1-link -> /nix/store/nv2y...-gen-a
home-manager-2-link -> /nix/store/k8nd...-gen-b
$ nix-env --profile P/home-manager --rollback
switching profile from version 2 to 1
$ readlink P/home-manager
home-manager-1-link
```

When Home Manager is a NixOS or nix-darwin module there is no Home Manager profile at all: the manual says the system profile then holds references to the Home Manager configurations, and the system activation is the driver (`internals/activation.html`).
`activate` decides what the "old generation" is from a different place than the profile: `setupVars` in `modules/lib-bash/activation-init.sh` reads `oldGenPath` from the `current-home` GC root under `$XDG_STATE_HOME/home-manager/gcroots` (default `~/.local/state/home-manager/gcroots`), and the script ends by re-pointing that root with `nix-store --realise "$newGenPath" --add-root`, while a temporary `new-home` root is removed by an `EXIT` trap (both guarded by the internal option `home.activationGenerateGcRoot`, default `true`, in `modules/home-environment.nix`).
The Nix manual's rule is what makes those roots work: symlinks under the gcroots directory that point at store paths keep the target and its closure alive.

### The activation script is Bash, and it is a DAG

The manual states it plainly: "The activation script is implemented in the Bash language and consists of initialization code followed by a number of activation script blocks."
The generated `activate` starts with `set -eu` and `set -o pipefail`, `cd $HOME`, and then sets `PATH` to nixpkgs `bash coreutils diffutils findutils gettext gnugrep gnused jq ncurses`, plus the Nix binaries, plus your inherited `PATH` unless `home.emptyActivationPath` is set (`activationBinPaths` in `modules/home-environment.nix`).
The deployed copy's shebang is a store path (`#!/nix/store/...-bash-5.3p15/bin/bash`, measured), so the system's `/bin/bash` never runs it; the same holds for the CLI, whose `DEP_PATH` (`home-manager/default.nix`) prepends coreutils, findutils, gettext, gnused, jq, less, ncurses, nixos-option and inetutils (for `hostname`).
Next come the backup environment variables, the argument loop for `--driver-version`, the sanity checks (`checkStringEq USER`, `checkPathEq HOME` using `-ef`, and `UID` when set) unless `SKIP_SANITY_CHECKS` is set, and the temporary GC root.

The blocks are the `home.activation` DAG: each entry is `entryAnywhere`, `entryAfter [...]` or `entryBefore [...]`, `lib.hm.dag.topoSort` serializes them, and a cycle is an `abort` at build time, so the script exists only if the ordering is satisfiable.
The order in a real generation on the macOS host (listed from the `Activating %s` notes of the deployed script, measured) is `checkFilesChanged`, `checkLinkTargets`, `writeBoundary`, `linkGeneration`, `installPackages`, `onFilesChange`, `setupLaunchAgents`, with two user-defined entries interleaved.
`writeBoundary` is the commit point: everything before it only reads, everything after it writes, which is why a collision aborts with nothing changed.

### The check phase: collisions before any write

`checkLinkTargets` runs `find "$newGenFiles" \( -type f -or -type l \) -exec bash check-link-targets.sh "$newGenFiles" {} +` (`modules/files.nix`; the script is `modules/files/check-link-targets.sh`).
That is the default file activator, `home.fileActivator = "legacy"`; the option's alternative `"putter"` replaces this check and the link phase below with an external tool (`putter check` and `putter apply` against `$XDG_STATE_HOME/home-manager/putter-state.json`), which the option text calls "not as hardened as the legacy alternative" and experimental, hidden from the documentation (`modules/files.nix` at `5f5abf5e`, as of 2026-11), and the generation's `putter.json` exists so that a later switch to it finds a compatible state.
For each file of the new generation, the target is `$HOME/<relative path>` and is classified with Bash builtins only; the source comment gives the reason: even one forked process per file "costs several milliseconds on some platforms (notably darwin)", which dominates activation when a profile carries hundreds of links.
The classification is:

- A path listed in `forcedPaths` (entries with `force = true`) skips the check entirely.
- A live symlink (`-L` and `-e`) is collected; all collected links are resolved with one `readlink -z -- "${linkTargets[@]}"`, and a link whose target does not match `"$(readlink -e /nix/store)"/*-home-manager-files/*` is a collision candidate, because it is not ours.
- Any other existing path (a regular file or directory) is a collision candidate; a dangling symlink is neither and is simply replaced later.

`checkCollision` then decides in this order: identical content (`cmp -s`) is only a warning ("will be skipped since they are the same"); otherwise, if the target is not a symlink and a backup command is set, that is accepted; otherwise, if a backup extension is set and `target.ext` does not exist (or `HOME_MANAGER_BACKUP_OVERWRITE` is set) that is a warning ("will be moved to"); everything else is an error, and all errors are printed after a multi-line hint (use `home-manager switch -b backup`, set `home-manager.backupFileExtension` or `backupCommand` for the module modes, or set `force = true`), then `exit 1`.

The script also contains a good piece of shell engineering.
Resolving many links with one `readlink -z` and reading records from `< <(...)` loses the exit status of `readlink` (the process substitution's status is not the loop's), and if one operand vanishes between classification and resolution, `readlink` prints no record for it, so every later record is compared against the wrong source.
The fix in the source is to count records: `if [[ $i -ne ${#linkTargets[@]} ]]` prints "A link target changed while resolving symlinks; retry activation." and exits 1, and the comment explains that the record count is the only signal available.

### The write phase: clean old, then link new

`linkGeneration` is `cleanOldGen` followed by `linkNewGen`; the source comment proves the order matters: with link sets FA (old) and FB (new), cleaning first gives the transitions FA -> FA intersect FB -> FB, "and a failure during the intermediate state FA intersect FB will not result in lost links because this set of links are in both the source and target generation."
(The lab's test 11 pins exactly that invariant in the model.)

`cleanOldGen` lists the old generation with `find ... -printf '%P\0' | xargs -0 bash cleanup "$newGenFiles"`, and for each relative path:

1. If the path exists in the new generation, keep it (it is retargeted by `linkNewGen`).
2. Else if the target's `readlink` does not match the same `*-home-manager-files/*` pattern, warn "Path '...' does not link into a Home Manager generation. Skipping delete." and leave it, which protects a link or file you replaced by hand.
3. Else `rm` the link and run `rmdir -p --ignore-fail-on-non-empty` on the relative parent from inside `$HOME` (so it can never try to remove `$HOME` itself).

`linkNewGen` is where master differs most from older releases: it classifies every target with builtins again, resolves existing symlinks with one `readlink -z`, skips links that already point at the right source, creates all missing parent directories in one `mkdir -p`, groups pending links by parent directory in associative arrays, and calls `ln -sfn -t "$targetDir" -- sources...` once per directory.
Targets occupied by a regular file or directory take a "slow path" that keeps the per-file logic: if a backup command or extension is set, move the file aside first (deleting an existing backup only with `HOME_MANAGER_BACKUP_OVERWRITE`), then skip if the target is still a regular file with identical content, else `mkdir -p` the parent and `ln -Tsf`, "which can still fail if the target is a directory, in which case we bail out".
The deployed older script uses the same `find ... -exec bash link {} +` skeleton, so the shape is stable; only the per-file forks were removed.

The flags are not decoration, and each is a GNU or BSD extension that POSIX `ln` does not have (POSIX.1-2024 `ln` defines only `-f -L -P -s`):

- `-n` (`--no-dereference`): GNU `ln.c` initializes `dereference_dest_dir_symlinks = true`, so plain `ln -sf SRC LINK` where `LINK` is a symlink to a directory takes POSIX's second synopsis form and creates `LINK/basename(SRC)` instead of replacing `LINK`; `-n` clears the flag.
  The lab's probe shows it (test 12).
- `-t DIR` and `-T`: GNU long options `--target-directory` and `--no-target-directory` (`ln.c`), which batch many sources into one `ln` and which a macOS `ln` does not have (its usage is `ln [-s [-F] | -L | -P] [-f | -i] [-hnv] ...`, measured).
- `-f`: POSIX describes `-f` as unlinking the destination and then linking; GNU coreutils since 8.27 (2017-03-08, NEWS: "no longer remove B before creating the new link") links to a random temporary name in the destination directory and then `renameat`s it over the destination (`force-link.c`), so a reader never sees a missing link.
  FreeBSD's `ln.c` does `unlink(target)` first when `-f` is given, so the BSD path has a window.

Finally `onFilesChange` runs each entry's `onChange` shell snippet if `checkFilesChanged` (which ran before linking, comparing the new store source with the current `$HOME` target using `cmp` or `diff -rq`) recorded a difference; the option text says it always runs for `recursive` entries.

### What the generated shell startup files contain

Home Manager only manages shells you enable (`programs.bash.enable`, `programs.zsh.enable`, `programs.fish.enable`); otherwise session variables are not set unless you source `hm-session-vars.sh` yourself, which the manual's FAQ says "should work in most Bourne-like shells".

The session variables file (`home.sessionVariablesPackage`) is built from this template (`modules/home-environment.nix`, `modules/lib/shell.nix`):

```sh
# Only source this once.
if [ -n "${__HM_SESS_VARS_SOURCED-}" ]; then return; fi
export __HM_SESS_VARS_SOURCED=1

export NAME="VALUE"
export PATH="/dir1:/dir2${PATH:+:}$PATH"
```

Three consequences follow from that text and are lab-tested: the guard is exported, so child shells inherit it and skip the file (test 16); `return` at the top level of a dot script is specified by POSIX (`return` stops "the current function or dot script", XCU 2.15); and `${PATH:+:}` adds the separator only when `PATH` is set and non-empty (XCU 2.6.2, Use Alternative Value), so there is no trailing empty entry, which would mean the current directory (test 17).
`export` is emitted as `export N="V"` with `V` inserted verbatim and the attribute set is walked in name order, so values are shell code and `BAR = "$FOO World!"` may read `FOO` before it is set; the option documentation says exactly that, and tells you to reference other variables inside Nix instead (test 18 shows a command substitution running).

Bash (`modules/programs/bash.nix`): `~/.bash_profile` sources `~/.profile` then `~/.bashrc`; `~/.profile` sources `hm-session-vars.sh`, the module's own variables and `profileExtra`; `~/.bashrc` runs `bashrcExtra` first, then `[[ $- == *i* ]] || return`, then history, shopts, aliases and `initExtra`, so `bashrcExtra` runs "even in non-interactive shells" as the option text warns.

Zsh (`modules/programs/zsh/default.nix`, order of reading from the zsh manual: `/etc/zshenv`, `$ZDOTDIR/.zshenv`, then for login shells `/etc/zprofile` and `.zprofile`, then for interactive shells `.zshrc`, then for login shells `.zlogin`):

- `.zshenv` gets the session variables inside `if [[ ! -o login ]]`, and `.zprofile` gets them unconditionally, so a login shell takes them from `.zprofile` and a non-login shell from `.zshenv`; the guard was added by Home Manager commit `04ec113f` ("zsh: load session vars from zprofile for login shells", fixing issue 2991), whose message says zsh reads `.zshenv` before the system login startup files and that on NixOS and macOS those later files can replace or reorder `PATH`, so `home.sessionPath` entries loaded from `.zshenv` may disappear or move behind system paths.
  The interaction with `/etc/zprofile` on macOS is the subject of [[PATH-Management-and-path_helper]].
- When `programs.zsh.dotDir` differs from `$HOME`, the module writes `~/.zshenv` as a one-line `source` of `$dotDir/.zshenv`, which exports `ZDOTDIR`; the default `dotDir` is `$HOME` unless `xdg.enable` is set and `home.stateVersion` is at least `26.05`, in which case it is `$XDG_CONFIG_HOME/zsh`, so bumping `stateVersion` moves your `.zshrc`.
- `.zshrc` is the concatenation of `programs.zsh.initContent` pieces ordered by `lib.mkOrder`: 510 `typeset -U path cdpath fpath manpath`, 520 an `fpath` loop over `${(z)NIX_PROFILES}` adding `site-functions`, `$ZSH_VERSION/functions` and `vendor-completions`, 530 keymap, 540 local variables, 570 `completionInit` (default `autoload -U compinit && compinit`, skipped when oh-my-zsh or prezto is enabled), 700 autosuggestions, 950 `setopt` list, 1100 aliases, 1150 directory hashes, 1200 syntax highlighting; a plain string is order 1000 ("General configuration" in the option text) and `mkAfter` is 1500.
- `envExtra` lands in `.zshenv`, which zsh reads for every instance including `zsh -c`, so anything slow there taxes every script (the zsh manual says to keep `/etc/zshenv` "as small as possible" for the same reason); the order table and the rest are the business of [[Startup-File-Decision-Table]], [[Writing-zsh-Completions]] and [[Prompt-Design-and-Performance]].

### mkOutOfStoreSymlink: the escape hatch, and its flake trap

`config.lib.file.mkOutOfStoreSymlink path` is, in `modules/files.nix`, `pkgs.runCommandLocal name { } "ln -s ${lib.escapeShellArg pathStr} $out"` with `pathStr = toString path`: a store path whose content is a symlink to an arbitrary absolute path.
The resulting chain is `~/foo` -> `home-manager-files/foo` -> `/nix/store/<hash>-foo` -> `/abs/path/foo`, so edits to the target need no switch, but adding or removing the link still does.
The trap is `toString ./bar` in a flake: flake sources are copied into the store, so the "path" is already a store path.
Measured by hand with a one-output flake evaluated through `path:` (Nix 2.34.7, 2026-11-28):

```text
$ nix eval "path:/work/flake1#p"       # p = toString ./bar
"/nix/store/6m37m8rw4ndazlx87wgif3hw7d38cccw-source/bar"
$ nix eval --impure --expr 'toString ./bar'
"/work/flake1/bar"
```

The out-of-store link then points at a frozen copy, which is why the vault's own setup ([[13-Agentic-AI/Agentic-Harness/components/dotfiles-nix|dotfiles-nix]]) keeps the checkout location as an enforced literal and asserts it equals the option that derives every path.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Store hash | 160-bit truncation of SHA-256 in Nix32, i.e. 32 characters (160 / 5 bits per character) | Nix manual 2.36.0 (as of 2026-11): Profiles page for the truncation, Store Path page for "20 hash bytes become 32 ASCII characters" |
| Files and links under the current generation's `home-files` on the macOS host | 20 | `find ... \( -type f -o -type l \) \| wc -l`, measured 2026-11-28 |
| Cost of one fork and exec | 1.748 s and 1.442 s for 1000 runs of `/usr/bin/true` in two runs = about 1.4 to 1.7 ms each; 1000 builtin-only loop iterations took 0.004 s | measured 2026-11-28, macOS Darwin 27.3.0 arm64, `/bin/bash` 3.2.57 |
| Implied saving of the no-fork classification loop | about 28 to 35 ms of spawn cost per 20 links, about 1.4 to 1.7 s per 1000 links (computed from the row above) | computed |
| `ARG_MAX` on the macOS host, bounding one `find -exec ... {} +` batch | 1048576 | `getconf ARG_MAX`, measured 2026-11-28 |
| `gen-version` and `--driver-version` | `1`, and the values `0` and `1` | `modules/home-environment.nix` at 5f5abf5e |
| Backup slots per managed file | 1 (`target.EXT`), replaced only if `HOME_MANAGER_BACKUP_OVERWRITE` is set | `check-link-targets.sh`, `files.nix` at 5f5abf5e |
| Release branches of Home Manager | `release-25.11`, `release-26.05`; master `hm-version` 26.11 | `git ls-remote` 2026-11-28; `hm-version` of the deployed generation; `release.json` at `5f5abf5e` |
| `ln -f` atomic replacement in GNU coreutils | since 8.27, 2017-03-08 | coreutils NEWS, section "release 8.27 (2017-03-08)", Changes in behavior |
| Lab: arguments seen by `find -exec ... {} +` vs lines seen by `find \| read` for two files, one with a newline in its name | 2 and 3 | lab test 13, asserted |
| Lab: PATH after the colon-plus prepend vs the naive prepend, starting from an empty `PATH` | `/hm/bin:/hm/sbin` and `/hm/bin:/hm/sbin:` | lab test 17, asserted |

## Portability

The cells below state what the lab asserts, what a cited source says, or what was measured by hand; the bats suite was run only under `sh` resolving to bash 5.3.15 (POSIX mode) on macOS, and the shell matrix was not run for this note, so the per-shell cells of the first table come from running the same commands as lab tests 15, 17 and 18 once by hand on the macOS host (2026-11-28: `/bin/sh` and `/bin/bash` 3.2.57, bash 5.3.15, zsh 5.9.2 with `-f` so the host's own Home Manager `.zshenv` could not pre-set the guard, dash, `/bin/ksh` ksh93u+ 2012-08-01); mksh, yash, posh and BusyBox ash were not run for this note, so the table has no column for them and the POSIX column is the only statement about them.

Generated shell code (the `hm-session-vars.sh` shape):

| Construct | POSIX sh | macOS bash 3.2 | bash 5.x | zsh native | zsh `--emulate sh` | dash | ksh93 |
|---|---|---|---|---|---|---|---|
| `return` at top level of a dot script | required (XCU 2.15, `return`: "stop executing the current function or dot script") | yes (test 15 commands, measured) | yes (lab test 15, run here) | yes (measured) | yes (measured) | yes (measured) | yes (measured, ksh93u+ 2012; ksh93u+m not measured) |
| `${PATH:+:}` leaves no trailing colon on empty `PATH` | required (XCU 2.6.2) | yes (test 17 commands, measured) | yes (lab test 17, run here) | yes (measured) | yes (measured) | yes (measured) | yes (measured, ksh93u+ 2012; ksh93u+m not measured) |
| Syntax error inside a dot script stops `. file && cmd` before `cmd` | whether the file is parsed whole or as a program is unspecified (XCU 2.15, `dot`), so only the `&&` form is portable | yes (test 18 commands, measured) | yes (lab test 18, run here) | yes (measured) | yes (measured) | yes (measured) | yes, and the shell continues with status 3 after the `&&` list (measured, ksh93u+ 2012; ksh93u+m not measured) |
| Last element of a pipeline runs in the current shell, so `... \| while read` can set a variable | no: each element is a subshell, "as an extension" any may run in the current environment (XCU 2.13) | subshell (measured, `/bin/sh`) | subshell (measured, bash 5.3.15) | current shell (measured, zsh 5.9.2) | subshell (measured, zsh 5.9.2 `--emulate sh` and `emulate sh`: `n=0`) | subshell (measured, dash) | current shell (measured, ksh93u+ 2012 `/bin/ksh`; ksh93u+m not measured) |
| Bash-only constructs of the activation script (`declare -A`, `[[ -v x ]]`, `< <(cmd)`) | not in POSIX | `declare -A` and `[[ -v HOME ]]` are rejected (measured) | accepted: the script runs under nixpkgs bash 5.3p15 (deployed shebang) | not used, not tested | not used, not tested | not used, not tested | not used, not tested |

yash 2.58.1 adds a wrinkle to test 17: it finds its `[` builtin only while `PATH` holds a `[` file, so with `PATH` empty the generated file's `if [ -n "${__HM_SESS_VARS_SOURCED-}" ]` guard fails with ``no such command `['`` (status 127) and the rest of the file still runs; the lab asserts that diagnostic and the same two `PATH` values there (measured in the Alpine shell matrix image).

Outside the table: yash's `<(cmd)` is process redirection, an extension not defined in POSIX, which has the same syntax as Bash and zsh process substitution but behaves differently (yash manual, Redirection page), so the Bash-only `< <(cmd)` form does not port there.

Utilities that the activation script and CLI call:

| Utility and flag | POSIX.1-2024 | GNU coreutils / findutils | FreeBSD and macOS | BusyBox | uutils |
|---|---|---|---|---|---|
| `readlink -z` and several operands | `readlink [-n] file`, one operand, no `-z` (readlink page) | `readlink.c` defines `--zero` (`-z`) | macOS usage is `readlink [-fn] [file ...]` and `-z` is rejected (measured) | one operand exactly and only `-f -n -v -s -q` (`readlink.c`, 1.36), so `-z` is rejected | `-z` and several operands (`readlink.rs`, as of 2026-11); lab test 14 takes its coreutils branch for any `readlink` whose `--version` contains `coreutils` |
| `readlink -e` | not specified (POSIX has `realpath -e`, `-E`) | yes | macOS `/usr/bin/readlink -e` fails with `illegal option -- e` (measured) | no `-e`; its `-f` behaves like coreutils `-e` (comment in `readlink.c`, 1.36) | yes, plus `-m` (`readlink.rs`, as of 2026-11) |
| `ln -sfn`, `-t`, `-T` | only `-f -L -P -s` (synopsis `ln [-fs] [-L\|-P]`) | `-n`, `-t`, `-T` in `ln.c` | `-h` and `-n` (macOS usage `[-hnv]`; FreeBSD `ln.c` maps both to `hflag`), no `-t`/`-T` | `-n` and `-T`, no `-t` (option string `sfnbS:vT` in `ln.c`, 1.36) | `-n`, `-t`, `-T` (`ln.rs`, as of 2026-11) |
| `ln -sf` over a symlink-to-directory | second synopsis form: link goes inside the directory | same (default `dereference_dest_dir_symlinks = true`) | same, measured on macOS `/bin/ln` | same: `ln.c` follows the destination symlink unless `-n` or `-T` is given (1.36) | same unless `-n`: `link_files_in_dir` checks `no_dereference` before treating a symlink destination as a file (`ln.rs`, as of 2026-11) |
| `ln -f` replacement is atomic | no: "equivalent to unlink()" first | yes since 8.27 (`force-link.c`: link to a same-directory temporary name, then `renameat`) | no: `unlink(target)` first in FreeBSD `ln.c` | no: `unlink(src)`, then `link` or `symlink` (`ln.c`, 1.36) | yes on Unix: `replace_link` in `uucore` links under a random `Cu` temporary name and uses `renameat`, matching GNU (`fs.rs`, as of 2026-11) |
| `find -printf '%P\0'` | not specified (the find page has `-print0` and no `-printf`) | used by the script with findutils from nixpkgs (`files.nix`) | macOS `/usr/bin/find` rejects it: `-printf: unknown primary or operator` (measured); FreeBSD 15.1 `find(1)` documents `-printf` with a `%P` directive (man page dated February 2026) | no `-printf`: the usage lists `-print` and `-print0` only (`find.c`, 1.36) | yes, `%P` and the `\0` escape (`printf.rs` in findutils, as of 2026-11) |
| `find ... -exec cmd {} +` and `xargs -0` | both specified (find page; xargs synopsis `[-E eofstr\|-0]`) | used by the script | `-exec +` works on macOS `find` (lab test 13, run here); macOS `xargs -0` keeps `a b` as one argument (measured) | both exist as build options (`FEATURE_FIND_EXEC_PLUS`, `FEATURE_XARGS_SUPPORT_ZERO_TERM`; `find.c`, `xargs.c`, 1.36) | `find` parses `-exec ... {} +` into a multi-exec matcher and `xargs` has `-0` (`matchers/mod.rs`, `xargs/mod.rs`, as of 2026-11) |

The practical reading: the activation machinery is portable because it brings its own Bash and GNU tools, and every non-portable construct above is a reason not to paste its snippets into a script that must run on a stock system.

## Worked example

The lab ([lab](../labs/21-nix-home-manager/)) is a POSIX sh model of the file half of activation, `hmfarm.sh`, plus small probes; it models the store as a directory, uses `cksum` for hashes, and replaces a link by `rm` then `ln` (so it is not atomic, unlike GNU `ln -f`).
Simplified excerpt of the check phase (the lab file also prints a hint block before the collision list):

```sh
check_gen() { # GEN: writes nothing, exits 1 on any collision
  newfiles=$(readlink "$1/home-files")
  list_files "$newfiles" >"$list"
  collisions=
  while IFS= read -r src; do
    rel=${src#"$newfiles"/}
    target=$HOME/$rel
    if [ -L "$target" ] && [ -e "$target" ]; then
      cur=$(readlink "$target")
      if ! is_owned "$cur"; then check_collision "$src" "$target"; fi
    elif [ -e "$target" ]; then
      check_collision "$src" "$target"
    fi
  done <"$list"
  if [ -n "$collisions" ]; then printf '%s' "$collisions"; exit 1; fi
}
```

Simplified excerpt of the write phase ordering (`is_owned` is a `case` on the quoted store prefix followed by `*-home-manager-files/*`):

```sh
check_gen "$3"
if [ "$2" != - ]; then clean_old "$2" "$3"; fi
link_gen "$3"
```

A captured run of the real lab script (paths shortened to `<tmp>` and checksums to `<crc>`; run once on 2026-11-28 under `sh` = bash 5.3.15), first against an existing different `.zshrc`, then on a clean home, then a second generation:

```text
$ hmfarm.sh switch STORE - g1        # ~/.zshrc already exists and differs
Please do one of the following:
- Set HM_BACKUP_EXT to move the file to a new location in the same directory.
- Remove the files below by hand.
Existing file '<tmp>/home/.zshrc' would be clobbered
$ hmfarm.sh switch STORE - g1        # after removing it
Creating home file links in <tmp>/home
$ ls -l .zshrc .a .config/x/y.toml
.a -> <tmp>/store/<crc>-home-manager-files/.a
.config/x/y.toml -> <tmp>/store/<crc>-home-manager-files/.config/x/y.toml
.zshrc -> <tmp>/store/<crc>-home-manager-files/.zshrc
$ hmfarm.sh switch STORE g1 g2       # g2 drops .a and y.toml, adds .gitconfig
Cleaning up orphan links from <tmp>/home
Creating home file links in <tmp>/home
$ ls -A
.gitconfig
.zshrc
```

The exact outputs the probes assert, and the bats result (18 tests, all `ok` under `sh` = bash 5.3.15 on macOS):

```text
probe-ln.sh:   ln -sf: created real/gen2
               after ln -sf: current -> real
               after ln -sfn: current -> gen2
probe-find.sh: find -exec: 2 arguments
               find | read: 3 lines
sessvars:      . vars.sh twice, PATH=/usr/bin  ->  /hm/bin:/hm/sbin:/usr/bin vi
               child shell, guard inherited    ->  1|
               PATH= then source vs naive      ->  /hm/bin:/hm/sbin|/hm/bin:/hm/sbin:
1..18
ok 1 first switch links each file through the store and creates real parent directories
...
ok 18 a session variable value is shell code: command substitution runs and a stray quote breaks the file
```

## Pitfalls

> [!warning] A pre-existing dotfile aborts the first switch
> Trigger: `~/.zshrc`, `~/.zshenv`, `~/.profile` or `~/.bashrc` already exists as a regular file with different content, which is the normal state of a machine you are migrating.
> Symptom: `Existing file '...' would be clobbered`, the multi-line hint, exit status 1, and nothing changed because the check phase precedes `writeBoundary` (lab test 6).
> Fix: move the files by hand, or use `home-manager switch -b backup`, or `home-manager.backupFileExtension` (module mode); `force = true` deletes silently and is the data-loss option.
> If `~/.zshrc.backup` already exists, the next attempt fails with "would be clobbered by backing up" instead of overwriting it (lab test 8).
> Set `HOME_MANAGER_BACKUP_OVERWRITE` only deliberately.

> [!warning] With a backup extension, "will be skipped" is not what happens
> Trigger: a regular file whose content equals the managed file, and a backup extension or command configured.
> Symptom: the check phase warns "will be skipped since they are the same", but in the write phase the slow path moves any non-symlink target aside first when a backup is configured and only then compares, so the file is backed up and replaced by a link (read from `files.nix`; modelled in lab test 10).
> Without a backup extension the identical file is left as a regular file, and a later generation that drops it will refuse to delete it because it does not link into a generation (lab test 9), so it silently stops tracking your configuration.
> Fix: remove identical pre-existing files before the first switch; do not rely on the warning text.

> [!warning] Session variables are shell code
> Trigger: `home.sessionVariables.GREETING = "a\"b"` or a value containing `$(...)` or a backtick, or `BAR = "$FOO World!"`.
> Symptom: the file `hm-session-vars.sh` contains `export GREETING="a"b"`, which is a syntax error that breaks every login shell that sources it, or `export GREETING="$(cmd)"`, which runs `cmd` at every login; `BAR` reads `FOO` before it is assigned because `exportAll` in `modules/lib/shell.nix` walks the attribute set with `lib.mapAttrsToList`, which is name order (lab test 18 proves the command substitution and the broken quote, not the ordering; the option documentation states the order caveat: "these variables may be set in any order").
> Fix: write a literal `$` as `\$` and a quote as `\"` in the Nix string if you want them literal, resolve cross-references in Nix (`config.home.sessionVariables.FOO`), and read the generated file once.

> [!warning] The exported once-guard hides later changes from running terminals
> Trigger: you change `home.sessionVariables` or `home.sessionPath`, switch, and open a new tab in a terminal or multiplexer server that was itself started from a shell that had already sourced the old file.
> Symptom: the new variable or `PATH` entry is missing, because the child shell inherits `__HM_SESS_VARS_SOURCED=1` and the file returns on its first line (lab test 16); the zsh-specific block has its own guard `__HM_ZSH_SESS_VARS_SOURCED`.
> Fix: log out, or restart the multiplexer server from a fresh login, or `unset __HM_SESS_VARS_SOURCED` and source the file again for a one-off.

> [!warning] mkOutOfStoreSymlink with a relative path in a pure flake points at a frozen copy
> Trigger: `config.lib.file.mkOutOfStoreSymlink ./config/nvim` inside a flake.
> Symptom: `toString ./config/nvim` is `/nix/store/<hash>-source/config/nvim` (captured above), so edits to your checkout never appear and the link needs a switch to update.
> Fix: pass an absolute path built from a literal or from `config.home.homeDirectory`, and assert the checkout location as the vault's setup does.

> [!warning] `ln -sf` onto a symlink to a directory links inside the directory
> Trigger: your own activation hook or `onChange` does `ln -sf NEW current` where `current` is a symlink to a directory.
> Symptom: `current` is unchanged and `NEW` appears inside the old directory (lab test 12; measured on macOS `/bin/ln`, and the default in GNU `ln.c`); Home Manager avoids it with `-n` and `-T`.
> Fix: use `ln -sfn` (GNU, BSD, macOS) or build a temporary link and `mv -T` it where `mv -T` exists; remember `-n` is not POSIX.

> [!warning] `find | while read` loses both data and variables
> Trigger: a helper that lists a generation's files with `find ... | while IFS= read -r f` and accumulates a counter or calls `exit` inside the loop.
> Symptom: a file name with a newline becomes two records (lab test 13: 3 lines for 2 files), and in shells where the last pipeline element is a subshell the counter is lost and `exit` leaves only the subshell: measured `n=0` in `/bin/sh` (bash 3.2), dash, bash 5.3.15 and zsh 5.9.2 under `--emulate sh`, but `n=2` in native zsh 5.9.2 and ksh93u+ 2012.
> Fix: use `find ... -exec cmd {} +` as Home Manager does, or write the list to a file and loop with `done < file` in the current shell (what the lab model does).

> [!warning] Copying activation snippets into portable scripts
> Trigger: reusing `readlink -z -- "${a[@]}"`, `declare -A`, `[[ -v x ]]` or `ln -t` in a script that must run on stock macOS or Alpine.
> Symptom: macOS `/usr/bin/readlink: illegal option -- z`, `/bin/bash: declare: -A: invalid option` and a `[[ -v HOME ]]` syntax error on bash 3.2 (all measured).
> Fix: keep such code behind a nixpkgs `bash` shebang, or write the POSIX form (one `readlink` per operand, a `case` on the prefix, `find -exec ... {} +`).

> [!warning] A heavy `.zshenv` taxes every zsh and a `stateVersion` bump moves files
> Trigger: heavy work in `programs.zsh.envExtra` (lands in `.zshenv`), or raising `home.stateVersion` to `26.05` or later with `xdg.enable = true`.
> Symptom: every `zsh -c` and every script that starts zsh pays for `.zshenv`; after the bump `.zshrc` appears under `~/.config/zsh`, the old `~/.zshrc` is cleaned as an orphan, and `~/.zshenv` becomes a one-line `source` of the new `.zshenv` that sets `ZDOTDIR`.
> Fix: keep `envExtra` to cheap exports; treat `stateVersion` as a migration with a diff of the generated file list (`find` over the old and new `home-files`).

## Security and robustness

- The store is world-readable: the generation files measured above are `-r--r--r--` owned by root. A secret in `home.file.<n>.text`, in `home.sessionVariables`, or in a `source` path that is copied into the store is readable by every local user.
  Keep secrets out of the Nix language and read them at runtime from a keychain or a mode-0600 file outside the store.
- `home.sessionVariables` values are pasted into double quotes unescaped, so a value derived from untrusted input (a branch name, a hostname from an external source) is command injection at login; treat the Nix string as shell source.
- `activate` runs as you, with `PATH` set to nixpkgs tools followed by your inherited `PATH` (unless `home.emptyActivationPath`), and every `onChange` snippet runs unquoted shell during activation; in module mode on macOS or NixOS the system activation is the driver, so review whatever it launches.
- The sanity checks refuse to run as the wrong user: `checkStringEq USER` compares `$USER` with `home.username` and `checkPathEq HOME` uses `-ef`, so `sudo home-manager switch` fails with a message like `USER is "root", expected "name"` (the format `'%s is "%s", expected "%s"'` of `checkStringEq` in `modules/lib-bash/activation-init.sh`, read from the source, not triggered here) unless `SKIP_SANITY_CHECKS` is set.
- `force = true` and the backup options are the two ways activation can destroy data; the design keeps the destructive part after `writeBoundary` and keeps one backup slot, so a second collision with an existing backup stops rather than overwrites.
- Races: the check and write phases are not one transaction (a file can appear between them) and the new link batch is per-directory atomic only where `ln -f` is (GNU coreutils 8.27 and later); the one race the authors handled explicitly is the vanished `readlink` operand, by counting records.
- `_i` in `lib/bash/home-manager.sh` does `printf "$(gettext "$msgid")\n" "$@"`, a format string fetched from a translation catalog; the catalogs ship in the store, so this is a robustness note (a `%` in a message must be a real directive), not an exploit.
- Reproducibility is only as good as the pins: `flake.lock` fixes the Home Manager and nixpkgs revisions, `nix flake update` moves them, and a bad update is undone by `--rollback` because old generations remain until you expire them (`home-manager expire-generations` uses GNU `find -not -newermt`).

## The principal's view

The decision is not "Nix or not" but "which files do I want to be build outputs".
Home Manager buys three things that dotfile managers (see [[Dotfiles-Managers]]) cannot: the whole environment (packages, shell startup files, services such as launchd agents) is one atomic, rollbackable unit; two machines with the same lock produce the same files; and a collision or a typo is caught at build time or in the check phase rather than at the next login.
It costs a slower edit loop (evaluate, build, switch), a second language for every shell setting, generated rc files whose order you must read (`mkOrder` numbers instead of line order), a Bash-and-GNU dependency inside activation, and version churn (`stateVersion`-dependent defaults, an activation implementation that changes underneath you, as the batched `linkNewGen` shows).

The pattern I would adopt and defend: let Home Manager own packages, program enablement, the fixed skeleton of `.zshenv`, `.zprofile`, `.profile`, and the data that must be reproducible; keep fast-moving, human-edited files (shell functions, editor config) in a git checkout linked with `mkOutOfStoreSymlink` and an enforced absolute location; keep the heavy interactive logic in plain zsh files that `initContent` merely sources, so startup cost stays visible and profilable; give each layer exactly one owner, which is the rule the harness repository states for its own layers.
Use something else when the machine cannot or should not hold a Nix store (locked-down servers, containers that exist for minutes), when the team edits configuration more often than it changes packages, or when a per-project environment is what you actually want, in which case [[direnv]] with a flake dev shell is the smaller tool.
The staff-level warning: do not hide a slow `.zshrc` behind a declarative option; the module makes the file reproducible, not fast.

## Interview questions

> [!question] L5: After `home-manager switch`, what is `~/.zshrc` and why can you not edit it?
>
> > [!success]- Answer
> > It is a symlink to a file inside `/nix/store/<hash>-home-manager-files/`, which is itself a symlink to a store file such as `<hash>-hm_..zshrc`.
> > Store paths are immutable and root-owned, so the file is read-only and its content is a function of your configuration.
> > You change the Nix source and switch, or you make that one path an out-of-store symlink to a file in your checkout.
> >
> > Follow-up: What do you give up with an out-of-store symlink?

> [!question] L5: Why does `ln -sf` work for replacing a file link but misbehave on a symlink to a directory?
>
> > [!success]- Answer
> > POSIX `ln` treats a last operand that names an existing directory as a target directory, and a symlink to a directory resolves to one.
> > So `ln -sf new current` creates `current/new` and leaves `current` pointing at the old directory.
> > GNU, BSD and macOS `ln` add `-n` (do not dereference), and Home Manager uses `-sfn` and `-T` for that reason.
> >
> > Follow-up: Which of those flags are in POSIX.1-2024?

> [!question] L5: Predict the output of `sh -c 'PATH=; PATH="/a:/b${PATH:+:}$PATH"; printf "%s\n" "$PATH"'` and of the same line with `PATH="/a:/b:$PATH"`.
>
> > [!success]- Answer
> > The first prints `/a:/b` and the second prints `/a:/b:`.
> > `${PATH:+:}` expands to nothing when `PATH` is unset or null, so no separator is added.
> > The trailing colon of the naive form is an empty entry, which commands resolve as the current directory.
> >
> > Follow-up: Does `${PATH+:}` (no colon) give the same result for `PATH=`?

> [!question] L6: Why does Home Manager check every target before it writes anything, and clean the old generation before linking the new one?
>
> > [!success]- Answer
> > The check phase runs before `writeBoundary`, so a collision aborts with no change to `$HOME`.
> > Cleaning first and linking second gives the transitions FA -> FA intersect FB -> FB.
> > A failure in the middle can only have removed links that the new generation does not need, so no link shared by both generations is lost.
> >
> > Follow-up: Is the whole switch atomic? What is and is not atomic?

> [!question] L6: Debug this helper. It should fail when any managed path already exists, but it never does.
>
> ```sh
> collisions=0
> find "$gen" -type l | while IFS= read -r f; do
>   [ -e "$HOME/${f#"$gen"/}" ] && collisions=$((collisions + 1))
> done
> [ "$collisions" -eq 0 ] || exit 1
> ```
>
> > [!success]- Answer
> > In `/bin/sh` (bash 3.2), dash and bash the last pipeline element is a subshell, so the increments are lost; POSIX says each element is in a subshell environment and only allows running some in the current shell as an extension, which native zsh and ksh93 do (zsh under `emulate sh` measured as a subshell).
> > A name containing a newline would also split into two records, and `exit` inside the loop would leave only the subshell.
> > Write the list to a file and use `done < "$list"`, or use `find -exec cmd {} +` as Home Manager does.
> >
> > Follow-up: What does `shopt -s lastpipe` change, and where does it exist?

> [!question] L6: You add `home.sessionVariables.EDITOR = "nvim"`, switch, and tmux panes still show the old value. Why?
>
> > [!success]- Answer
> > `hm-session-vars.sh` begins with a guard on `__HM_SESS_VARS_SOURCED`, and the file exports that guard.
> > The tmux server was started from a shell that already sourced the old file, so every child inherits the guard and skips the new file.
> > Restart the server from a fresh login, or unset the guard and source the file once.
> >
> > Follow-up: Why does a login zsh read the variables from `.zprofile` while a non-login zsh reads them from `.zshenv`?

> [!question] L7: Review `readlink -z -- "${targets[@]}"` read with `while IFS= read -r -d "" cur; do ... i=$((i + 1)); done < <(...)`. What is wrong and how does Home Manager defend against it?
>
> > [!success]- Answer
> > The exit status of `readlink` is lost through the process substitution, and if one operand disappears, `readlink` prints no record for it, so every later record lines up with the wrong target and a foreign link could pass as ours.
> > Home Manager counts records and aborts with "A link target changed while resolving symlinks; retry activation." if the count differs from the operand count.
> > The pattern also needs Bash 4 or later and GNU `readlink`, since POSIX `readlink` takes one operand and has no `-z`.
> >
> > Follow-up: How would you restructure it to be POSIX and still avoid one fork per file?

> [!question] L7: Design question: you want instant edits to your zsh functions but reproducible packages. What do you put in Home Manager and what do you leave outside?
>
> > [!success]- Answer
> > Put packages, `programs.zsh.enable` and the generated skeleton in Home Manager, and have `initContent` source one plain file from your checkout, or link that file with `mkOutOfStoreSymlink` and an absolute, asserted path.
> > Do not use `toString ./file` in a flake, because it points at the store copy.
> > You trade pure reproducibility of that file for a zero-latency edit loop, and you must put the checkout under the same backup and review process as the flake.
> >
> > Follow-up: How would you detect that the out-of-store link target is missing on a new machine?

> [!question] L7: Predict the output.
>
> ```sh
> mkdir real; ln -s real current; : > gen2
> ln -sf "$PWD/gen2" current
> ls real; readlink current
> ln -sfn "$PWD/gen2" current
> readlink current
> ```
>
> > [!success]- Answer
> > The first `ls real` prints `gen2` and `readlink current` prints `real`.
> > After `ln -sfn` the final `readlink current` prints the absolute path of `gen2`.
> > This is the lab's `probe-ln.sh` result on macOS and with GNU `ln.c` semantics.
> >
> > Follow-up: Which implementations replace the symlink atomically, and which unlink first?

## Related

Prerequisites: [[Dotfiles-Managers]], [[Startup-File-Decision-Table]]

Next: [[direnv]]

See also: [[13-Agentic-AI/Agentic-Harness/components/dotfiles-nix|dotfiles-nix]], [[PATH-Management-and-path_helper]], [[Writing-zsh-Completions]], [[Prompt-Design-and-Performance]]

Across the vault: [[Nix-Store-Derivations-and-Flakes-Internals]].

## Further reading

- Home Manager manual, Activation: https://nix-community.github.io/home-manager/internals/activation.html - the contract between driver and `activate`, `gen-version`, and the module modes.
- Home Manager `modules/files.nix` at `5f5abf5e`: https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/files.nix - the check, clean and link implementation with the authors' comments on ordering and fork cost.
- Home Manager `modules/files/check-link-targets.sh` at `5f5abf5e`: https://github.com/nix-community/home-manager/blob/5f5abf5eb8de62d954232f3797b5bf4505656b91/modules/files/check-link-targets.sh - the collision classifier and the record-count guard.
- Home Manager FAQ, session variables and collisions: https://nix-community.github.io/home-manager/faq/session-variables.html and https://nix-community.github.io/home-manager/faq/collision.html - what is supported and the package collision case.
- Nix manual, Profiles: https://nix.dev/manual/nix/latest/package-management/profiles.html - generations, atomic profile switch, rollback.
- Nix manual, Garbage Collector Roots: https://nix.dev/manual/nix/latest/package-management/garbage-collector-roots.html - why the out-link and `current-home` root keep a generation alive.
- POSIX.1-2024 `ln`, `readlink`, `find`, `xargs`: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ln.html - the portable baseline against which every flag above is an extension.
- POSIX.1-2024 Shell Command Language: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - `return` in dot scripts (2.15), Use Alternative Value (2.6.2), pipelines and subshells (2.13).
- GNU coreutils `src/force-link.c` and `NEWS` (8.27): https://raw.githubusercontent.com/coreutils/coreutils/master/src/force-link.c - the atomic `ln -f` and when it arrived.
- FreeBSD `bin/ln/ln.c`: https://raw.githubusercontent.com/freebsd/freebsd-src/main/bin/ln/ln.c - the unlink-first behavior of BSD `ln -f` and the `-h` option.
- zsh manual, Startup/Shutdown Files: https://zsh.sourceforge.io/Doc/Release/Files.html - the read order of `.zshenv`, `.zprofile`, `.zshrc`, `.zlogin` and `ZDOTDIR`.
