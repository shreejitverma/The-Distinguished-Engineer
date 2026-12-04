---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/aspiers/stow/master/lib/Stow.pm.in"
  - "https://raw.githubusercontent.com/aspiers/stow/master/doc/stow.texi"
  - "https://raw.githubusercontent.com/aspiers/stow/master/NEWS"
  - "https://raw.githubusercontent.com/aspiers/stow/master/default-ignore-list"
  - "https://raw.githubusercontent.com/thoughtbot/rcm/main/man/rcup.1"
  - "https://raw.githubusercontent.com/thoughtbot/rcm/main/man/rcrc.5"
  - "https://raw.githubusercontent.com/anishathalye/dotbot/master/README.md"
  - "https://www.atlassian.com/git/tutorials/dotfiles"
  - "https://raw.githubusercontent.com/yadm-dev/yadm/master/yadm"
  - "https://raw.githubusercontent.com/yadm-dev/yadm/master/yadm.1"
  - "https://www.chezmoi.io/reference/concepts/"
  - "https://www.chezmoi.io/reference/source-state-attributes/"
  - "https://www.chezmoi.io/user-guide/frequently-asked-questions/design/"
  - "https://www.chezmoi.io/user-guide/use-scripts-to-perform-actions/"
  - "https://www.chezmoi.io/reference/special-files/chezmoiignore/"
  - "https://www.chezmoi.io/reference/commands/init/"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ln.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/readlink.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cksum.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/symlink.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://man7.org/linux/man-pages/man7/symlink.7.html"
  - "https://man7.org/linux/man-pages/man2/rename.2.html"
  - "https://git-scm.com/docs/git"
  - "https://git-scm.com/docs/git-config"
  - "https://git-scm.com/docs/gitformat-index"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/ln.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/mv.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/ln.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/mv.c"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/ln/src/ln.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/mv/src/mv.rs"
  - "https://man.freebsd.org/cgi/man.cgi?query=ln&sektion=1&format=ascii"
  - "https://man.freebsd.org/cgi/man.cgi?query=mv&sektion=1&format=ascii"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-24765"
  - "https://specifications.freedesktop.org/basedir/latest/"
  - "https://docs.github.com/en/codespaces/setting-your-user-preferences/personalizing-github-codespaces-for-your-account"
---

# Dotfiles Managers

> [!summary] Claim
> A dotfiles manager is a reconciler between a version-controlled source tree and the live home directory, and the choice that matters is how it materializes that tree - as symlinks, as an in-place git checkout, or as rendered copies - because that choice fixes which permissions, per-machine variation, and secrets it can express, what can drift silently, and whether a change can ever be atomic.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: every manager reads a source tree, plans, then makes the home directory match it by one of three materializations: `symlink(2)` (Stow, rcm, dotbot), a git work tree checked out in place (the bare-repository recipe, yadm), or rendering plus a temp-file-and-`rename(2)` write (chezmoi); the good ones decide every action before changing anything.
- Rule: choose the materialization by what must differ per machine and what must stay private, then require three properties of whatever you choose: a dry run, a re-run that changes nothing, and a refusal to overwrite a local edit without an explicit flag.
- Trap: the live file and the source drift apart silently - git stores only `644` and `755` for regular files so a `600` secret returns as `644` (`gitformat-index`), a symlinked directory lets applications write straight into the repository, and `--adopt` or `checkout -f` replace your edits without a backup.
- Portability fact: `ln -sf new link` where `link` is a symlink to a directory creates the new link inside that directory (POSIX `ln`), so replacing a link needs `-n` (GNU, BSD, BusyBox, uutils), and a `config` wrapper that forwards an unquoted `$@` re-splits and re-globs its arguments in every shell except native zsh.
- When not to use one: for a fleet of machines you do not personally own (use configuration management), for secrets (use a password manager or `age`), and for reproducing packages as well as config (use Nix, the next note, [[Nix-home-manager]]).

## Mental model

```mermaid
flowchart LR
  SRC["source of truth<br/>git repository"] --> PLAN["plan<br/>read source and live home"]
  PLAN -->|"any conflict"| STOP["stop<br/>change nothing"]
  PLAN -->|"no conflict"| MAT{"materialize"}
  MAT -->|"symlink farm<br/>Stow, rcm, dotbot"| LNK["symlink(2)<br/>home/.vimrc -> repo file"]
  MAT -->|"git work tree<br/>bare repo, yadm"| WT["checkout writes<br/>the file in place"]
  MAT -->|"render and copy<br/>chezmoi"| CP["temp file, chmod,<br/>rename(2) into place"]
  LNK --> HOME["live home directory"]
  WT --> HOME
  CP --> HOME
  HOME -->|"edit in place, app writes"| DRIFT["drift"]
  DRIFT -->|"next run detects or hides it"| PLAN
```

The source repository is the only thing you review, so every manager starts by reading it and the live home directory and building a plan.
A plan with a conflict stops before the first write (Stow since 2.0, the lab's `farm.sh`); a plan without one is executed through one of three materializations.
A symlink makes the home path a pointer to the repository file, so edits are visible both ways at once and nothing can differ - but the file's mode, content, and name are then the repository's, and anything that writes through the link writes into the repository.
A git work tree makes the home path the repository's own checkout, so git's index is the state and git's mode model is the limit.
A rendered copy makes the home path a value computed from the source plus machine data, which is why it can carry permissions, templates, and decrypted secrets, and why it needs a record of what it last wrote to notice that you edited the copy.
The bottom arrow is the whole maintenance problem: the live file is edited by you and by applications, so the question for each design is whether the next run notices, hides, or destroys that drift.

## How it works

### The reconciliation model every manager shares

chezmoi's concepts page gives the clearest vocabulary (as of 2026-11): the destination directory is what is managed (usually `~`), a target is one file, directory, or symlink in it, the destination state is what is there now, the source state is the declaration in the source directory (default `~/.local/share/chezmoi`), the config file holds machine-specific data (default `~/.config/chezmoi/chezmoi.toml`), and the target state is computed from source state, config, and destination state.
The XDG Base Directory specification supplies those defaults: `$XDG_DATA_HOME` falls back to `$HOME/.local/share`, `$XDG_CONFIG_HOME` to `$HOME/.config`, and `$XDG_STATE_HOME` to `$HOME/.local/state`, each when unset or empty (XDG Base Directory Specification, "Environment variables").
yadm keeps its repository under `$XDG_DATA_HOME/yadm`, defaulting to `$HOME/.local/share/yadm` (`yadm.1`, FILES), so its repository is never `~/.git`.

Four questions separate the tools:

| Manager | Materializes as | Per-machine variation | What it remembers | Source layout |
|---|---|---|---|---|
| GNU Stow (Perl; top NEWS entry 2.4.1, as of 2026-11) | relative symlinks, folded into directory links where possible | none built in; you choose which packages to stow | nothing; ownership is inferred from each link's text | one directory per package, mirroring the target tree |
| rcm (`rcup`) | symlinks (copies with `-C` or `COPY_ALWAYS`) | `host-NAME/` and `tag-NAME/` directories | nothing | undotted names under `~/.dotfiles`, dot added on install |
| dotbot | `link:` entries, symlink or hard link, plus `shell:` steps | the YAML config you write | nothing documented in its README | a YAML or JSON `install.conf.yaml` that names every link |
| Atlassian recipe | in-place git checkout | branches | git's index | the repository mirrors the home directory |
| yadm 3.5.0 (`VERSION` in the `yadm` script, as of 2026-11) | in-place git checkout, plus symlinks for alternates | `##` filename suffixes, templates, a `bootstrap` hook | git's index | the repository mirrors the home directory |
| chezmoi | rendered copies (symlinks only on request) | templates, `.chezmoiignore`, config data, password-manager lookups | a persistent state for scripts and entries, plus the source | one flat tree with attribute-encoded names |

### Symlinks as the unit: what the kernel actually stores

`symlink()` creates a name that contains a string; the string is "treated only as a string and shall not be validated as a pathname", and the file mode bits of the link are unspecified (POSIX.1-2024 XSH `symlink`).
On Linux the permissions of an ordinary symbolic link are always `0777` and unused, but the link's ownership matters when it is removed or renamed in a sticky directory and when `fs.protected_symlinks` is set (`symlink(7)`, "Symbolic link ownership, permissions, and timestamps").
A relative link is resolved starting from the directory that contains the link, not from the process's working directory (Stow manual, "Terminology"), which is the reason a Stow link text carries one `../` per directory level.
The number of links a lookup may traverse is bounded: POSIX gives a minimum of `{_POSIX_SYMLOOP_MAX}` = 8 and an implementation limit `{SYMLOOP_MAX}` (POSIX.1-2024 XBD `limits.h`); on the macOS machine used here `getconf SYMLOOP_MAX` prints 32 and a chain of links first failed with `ELOOP` at depth 33 (measured 2026-11-28); in the shell matrix's Debian 13 image glibc's `getconf SYMLOOP_MAX` prints `undefined`, and a chain of 40 links resolves while 41 fails (measured 2026-11-28).

The whole design of a symlink farm follows from one fact: the link is the state.
Nothing is recorded anywhere else, so ownership has to be inferred from the link text.
Stow does exactly that: `link_dest_within_stow_dir` removes the stow directory prefix from a link destination and takes the first remaining component as the package, and `find_stowed_path` returns "not owned" for an absolute destination because "Symlink points to an absolute path, therefore it cannot be owned by Stow" (Stow `lib/Stow.pm.in`, both functions).
The lab's `farm.sh` reproduces that rule in `owned()`.

### The Stow algorithm, down to the function

Stow 2.0 and later works in two phases: it first scans for conflicts and, "if any conflicts are found, they are displayed and then Stow terminates without making any modifications to the filesystem" (Stow manual, "Deferred Operation"); before 2.0 a conflict could abort mid-run and leave a half-stowed tree.
The recursion is `stow_contents` (sorted listing of a package directory, skipping ignored names, optionally renaming `dot-` to `.` under `--dotfiles`) calling `stow_node` for each entry (Stow `lib/Stow.pm.in`).
For an entry, `stow_node` does this, in order:

1. If the package entry is itself an absolute symlink it is a conflict ("Absolute symlinks cannot be unstowed").
2. It computes the link text as `'../' x $level` joined with the path from the target to the package entry, where `$level` is the number of slashes in the package-relative path.
3. If the target already is a symlink, it asks `find_stowed_path` whether stow owns it; a foreign link is a conflict, an owned link whose destination no longer exists is replaced with the wanted link, a link already equal to the wanted text is skipped, and a link into a different package is either deferred, overridden, or, when both ends are directories, unfolded: the old link is removed, a real directory is made, and both packages are stowed into it.
4. If the target is a real directory it recurses; if it is a plain file it is a conflict unless `--adopt` is set, in which case `do_mv` moves the file into the package and `do_link` links it.
5. If `--no-folding` is set and the entry is a directory it makes the directory and recurses.
6. Otherwise it links the entry itself.

Tree folding is the sixth step applied to a directory: when the target path does not exist and the package entry is a directory, one symlink replaces the whole subtree ("Stow attempts to do this with as few symlinks as possible", Stow manual, "Tree folding").
The inverse, `foldable` and `fold_tree`, runs when unstowing leaves a directory whose entries are all links into one parent inside one package: it unlinks them, removes the directory, and links the directory itself.
`--no-folding` disables both directions.
The default ignore list is a list of Perl regexes (`RCS`, `.+,v`, `CVS`, `\.git`, `\.gitignore`, `\.gitmodules`, `.+~`, `\#.*\#`, `^/README.*`, `^/LICENSE.*`, `^/COPYING`, and others); a regex containing `/` is matched against the package-relative path prefixed with `/`, one without is matched against the basename, both anchored at both ends, and a package's own `.stow-local-ignore` replaces the global `~/.stow-global-ignore`, which replaces the built-in list (Stow manual, "Types And Syntax Of Ignore Lists"; `default-ignore-list`).
Release 2.4.1 fixed a real interaction: with `--dotfiles`, a package file `dot-gitignore` was translated to `.gitignore` and then dropped by the default ignore list, so Stow now ignores by the name in the package, not the translated name (Stow NEWS, 2.4.1).

### rcm and dotbot, the same idea with different bookkeeping

`rcup` installs "any non-dot non-meta file or directory under your dotfiles directory" as a dotfile: files become symlinks, directories are made as real directories with symlinked files inside (so `~/.vim/autoload` is a real directory and `haskell.vim` inside it is the link), unless `SYMLINK_DIRS` lists a pattern, in which case the directory itself is linked; `-C` copies instead, and `COPY_ALWAYS` in `rcrc` lists files that must always be copies (`rcup(1)`, DIRECTORY LAYOUT and ALGORITHM; `rcrc(5)`).
Machine variation is directory-based: `host-HOSTNAME/` applies only on that host and `tag-NAME/` only when installing with that tag.
Hooks live in `hooks/pre-up` and `hooks/post-up`, "run every time `rcup` is run, and therefore must be idempotent" (`rcup(1)`).
`rcrc` is "POSIX shell" that every rcm program sources (`rcrc(5)`), so a config file there is code, not data.
`rcup -g` prints a standalone shell script of the run without touching the filesystem, which is a dry run that can be reviewed and then executed.

dotbot inverts the layout: you list every link in `install.conf.yaml` (`link`, `create`, `shell`, `clean`, `defaults`), each `link` entry has options such as `relink` ("removes the old link if it's a symlink"), `force` ("force removes the old link, file or folder"), `create`, and `type: symlink|hardlink`, and its README states that "bootstrap configurations should be idempotent" (dotbot README, Configuration and Directives).
Its glob option inherits `glob.glob` semantics, so a pattern like `config/*` does not match names that begin with a dot (dotbot README, Link).

### The bare-repository recipe and yadm: git as the materializer

Git separates the repository from the work tree: `GIT_DIR` names the repository, `GIT_WORK_TREE` the work tree root, and `core.worktree` records the same thing in the repository's config, relative to the git directory if not absolute, overridable by `GIT_WORK_TREE` or `--work-tree` (`git(1)` environment variables; `git-config(1)` `core.worktree`).
The Atlassian recipe uses this directly: `git clone --bare URL $HOME/.cfg`, then every command is `git --git-dir=$HOME/.cfg/ --work-tree=$HOME ...`, and `status.showUntrackedFiles no` stops `status` from listing the rest of the home directory (Atlassian tutorial).
The reason for that last setting is in the documentation: showing untracked files "means that Git needs to `lstat()` all the files in the whole repository, which might be slow on some systems" (`git-config(1)`, `status.showUntrackedFiles`), and here the "repository" is `$HOME`.
yadm automates the same thing and records it in config: its `configure_repo` function runs `git config core.bare false`, `git config core.worktree "$YADM_WORK"`, `git config status.showUntrackedFiles no`, and `git config yadm.managed true`, and its initializer runs `git init --shared=0600 --bare` into the data directory; its clone clones with `-c core.sharedrepository=0600 --no-checkout --separate-git-dir`, then resets the index (which `--no-checkout` leaves empty), checks out only the tracked files that are missing from the work tree, and leaves any local file whose content differs unmodified, printing a note that suggests `yadm checkout` to overwrite it (yadm 3.5.0 `yadm`, `configure_repo`, `init`, `clone`).
Running a bare repository with `core.bare false` and `core.worktree` set is why `yadm status` needs no `--work-tree` flag; the lab's `bare.sh worktree` shows that a plain bare repository answers `status` with exit status 128 and that setting those two keys makes `add` and `status` work.

Because the work tree is the home directory, git's own limits become the manager's limits.
The index records a mode per entry, and "only 0755 and 0644 are valid for regular files" (`gitformat-index`, entry mode); the other mode is `120000` for a symlink.
A file committed as `0600` is therefore checked out as `0666` or `0777` minus the umask, so `0644` or `0755` under the common umask `022` and `0600` or `0700` only because the umask is `077` (lab: `bare.sh modes`).
yadm compensates in code: `yadm perms` runs `chmod -f go-rwx` over `.ssh`, the GnuPG directory, and the encrypted archive, and a clone creates `.ssh` with `mkdir -m 0700` when the repository tracks it (yadm `perms`, `assert_private_dirs`).
Per-machine variation in yadm is filename-based: a file `example.txt##os.Darwin,hostname.host1` is linked as `example.txt` when its conditions hold, ranked by attribute weight and then by condition count, with `##default` as the fallback; `yadm.alt-copy` makes the alternates copies instead of links, "because some systems may not properly support symlinks" (`yadm.1`, ALTERNATES).
The `bootstrap` command runs `$HOME/.config/yadm/bootstrap`, which a clone offers to run (`yadm.1`).
Encryption is an archive: `yadm encrypt` bundles the files listed in the encrypt list with `gpg` (the default) or `openssl` (`yadm.cipher`).

Git's repository discovery is the part that bites people who skip the bare repository.
`git init` directly in `$HOME` makes every directory below it a work tree of that repository, so a prompt that runs `git rev-parse` in `~/project` finds `~/.git`; with `GIT_CEILING_DIRECTORIES` set to a list of absolute paths git will not "chdir up into" them while searching, although it "will not exclude the current working directory" (`git(1)`), and the lab's `bare.sh discover` shows the three cases: a bare repository is not found, `git init` in `$HOME` is found at `$HOME`, and a ceiling of `$HOME` stops the search.
The same upward search is the surface of CVE-2022-24765: an untrusted party could create `C:\.git` on a multi-user Windows machine and "Git would then respect any config in said Git directory" (NVD, CVE-2022-24765); Git answered with the `safe.directory` ownership check covered in [[Git-Expert-Config]].

### The render-and-copy model: chezmoi

chezmoi stores every target as a regular file or directory in the source directory and encodes metadata in name prefixes (chezmoi source state attributes, as of 2026-11): `dot_` (leading dot), `private_` (remove group and world permissions), `executable_`, `readonly_`, `empty_`, `encrypted_`, `exact_` (remove anything not managed), `external_` (ignore attributes in child entries), `literal_` (stop parsing prefixes), `symlink_`, `create_`, `modify_`, `remove_`, `run_`, `once_`, `onchange_`, `before_`, `after_`, and the suffix `.tmpl` for templates; "the order of prefixes is important", and each target type allows a fixed ordered subset, for example `encrypted_`, `private_`, `readonly_`, `empty_`, `executable_`, `dot_` for a regular file.
The design FAQ explains why: attributes in the filename are unambiguously tied to one file, a change is a rename that touches only that file, and the mapping from source to target is "1:1 ... bi-directional and unambiguous"; the cost it names is that everything in one target directory must be in one source directory.
The permissions it can represent are `0o644`, `0o755`, `0o600`, `0o700`, `0o444`, `0o555`, `0o400`, and `0o500` for files and `0o755`, `0o700`, `0o500` for directories, "in practice ... all permissions typically used for dotfiles" (chezmoi design FAQ).
The lab's `apply.sh decode` implements the `dot_`, `private_`, `executable_`, and `symlink_` subset with the documented prefix order.

The FAQ is explicit about why chezmoi does not default to symlinks: symlink mode "cannot be used for private files because git does not persist group and world permission bits", nor for executables, encrypted files, templates, or whole directories, and the only advantage it concedes is that edits in the source are visible immediately (chezmoi design FAQ, "Why doesn't chezmoi use symlinks like GNU Stow?" and "What are the limitations of chezmoi's symlink mode?").
Scripts are the escape hatch and the danger: `run_` scripts run on every `apply`, in alphabetical order, between the file updates; `run_onchange_` scripts run when the content changes; `run_once_` scripts run once per unique content hash, with the SHA-256 of the template output stored in a database, "even under a different filename"; chezmoi writes the script to a temporary directory with the executable bit set and runs it with `exec(3)`, so it needs a `#!` line (chezmoi scripts guide).
The docs say outright that "scripts break chezmoi's declarative approach", that all scripts "should be idempotent, including `run_onchange_` and `run_once_` scripts", and give the commands that clear the state (`chezmoi state delete-bucket --bucket=entryState` and `--bucket=scriptState`).
`.chezmoiignore` is itself a template (so a file can be skipped on one machine only) and matches against the target path, not the source path (chezmoi `.chezmoiignore` reference).
`chezmoi init --apply USER` clones and applies in one step, and `--one-shot` is "the equivalent of `--apply`, `--depth=1`, `--force`, `--purge`, and `--purge-binary`", meant to "install your dotfiles with chezmoi and then remove all traces of chezmoi from the system" for temporary environments such as containers (chezmoi `init` reference).

The lab's `apply.sh` is a small model of the three-way idea.
It records, per target, the checksum it last wrote; on the next run a target whose content equals the new source is left alone, a target whose content equals the recorded checksum is overwritten (the source changed, you did not), and any other target is reported as `DRIFT` and kept, with its old record carried forward so it is reported again next time.
The write itself is a private temp file in the destination directory followed by `chmod` and `rename(2)`:

```sh
# put_file SRCFILE DESTFILE MODE: write through a private temp file and rename(2) it into place.
put_file() {
  pf_tmp=$2.apply.$$
  (
    umask 077
    cat "$1" >"$pf_tmp"
  ) || return 1
  chmod "$3" "$pf_tmp" && mv -f "$pf_tmp" "$2"
}
```

Two details carry the design.
The temp file is created under `umask 077` so a secret is never world-readable even for the instant before `chmod`, and it lives in the destination directory because `rename(2)` fails with `EXDEV` across mount points (`rename(2)`, ERRORS), so a temp file in `/tmp` would not be atomic or would not work at all.

### Replacing a symlink is not atomic unless you use rename(2)

Every symlink-based manager eventually has to replace a link, and `ln -sf` is not the tool.
POSIX defines `ln -f` as "equivalent to the `unlink()` function" on the destination followed by creating the new link, so two system calls with a window between them in which the name does not exist (POSIX.1-2024 XCU `ln`, DESCRIPTION).
The second hazard is directory dereferencing: if the final operand "names an existing directory", `ln` uses the second synopsis form and creates the link inside that directory, and a symlink to a directory names a directory, so `ln -sf new link` makes `link/new` instead of replacing `link`.
GNU `ln` documents the fix in its source: the default is `dereference_dest_dir_symlinks = true`, and "the command `ln --force --no-dereference file symlink-to-dir` deletes symlink-to-dir before creating the new link" (coreutils `src/ln.c`); FreeBSD's `-h` (and `-n`, "same as -h, for compatibility with other ln implementations") do the same and are documented as non-standard (FreeBSD `ln(1)`); BusyBox accepts `-n` and `-T` (BusyBox `coreutils/ln.c`, option string `"sfnbS:vT"`); uutils declares both `-n` and `-T` (uutils `ln.rs`).
`mv` has the same trap: POSIX `mv` treats a destination that is "a symbolic link referring to an existing directory" as a directory and moves the source into it, so `mv tmp link` does not replace `link` (POSIX.1-2024 XCU `mv`).
The portable cure is to skip the utilities for the final step: `rename(2)` "shall operate on the symbolic link itself, and shall not resolve the last component", and when the new name exists "a directory entry named new shall remain visible to other threads throughout the renaming operation" (POSIX.1-2024 XSH `rename`; `rename(2)` says the same: "there is no point at which another process attempting to access newpath will find it missing").
From a shell the available spellings are `mv -T` (GNU `mv.c` defines `no-target-directory`/`T`; BusyBox `mv.c` lists it; uutils declares it) and `mv -h` (FreeBSD `mv(1)`: "do not follow it ... rename the file source to the destination path target rather than moving source into the directory"); macOS `mv` accepts `-h` and rejects `-T` (measured 2026-11-28, macOS 27.3).

The lab measures the difference with `swap.c`: a parent swaps a link 20000 times between two targets while a child reads it in a loop.
On this machine (macOS 27.3, arm64, one run each, not a benchmark):

| Method | Swaps | Child reads | Reads that found no link (`ENOENT`) |
|---|---|---|---|
| `symlink` a temp name, then `rename(2)` it over the link | 20000 | 1,261,759 | 0 |
| `unlink`, then `symlink` (what `ln -sf` does) | 20000 | 767,640 | 483,985 |

Two earlier runs gave 0 of about 1.75 and 1.84 million reads for `rename`, and 800,665 of 1,218,657 and 867,494 of 1,331,654 for `unlink` plus `symlink`.
The point is the zero, not the ratio: a login shell sourcing `~/.zshrc` during a re-apply can find no file at all.

### What an application sees: editors and the rename that detaches a link

A tool that saves by writing a temporary file and renaming it over the original does not write through a symlink; by the same `rename` rule it replaces the link ("If the new argument points to a pathname of a symbolic link, the symbolic link shall be removed", POSIX.1-2024 XSH `rename`).
The lab's test `a tool that saves by writing a temp file and renaming it detaches a symlinked config from the repository` shows the result: the home path becomes a regular file with the new content, and the repository file is unchanged.
Under a symlink farm this fails quietly: the edit works, the next `git status` in the repository shows nothing, and the config has silently left version control.

### Bootstrapping

Every manager needs something installed before it can install your dotfiles, and each answers differently.
Codespaces clones your dotfiles repository and "looks for one of the following files": `install.sh`, `install`, `bootstrap.sh`, `bootstrap`, `script/bootstrap`, `setup.sh`, `setup`, `script/setup`, and if none exists it symlinks every top-level file or directory that starts with `.` into `$HOME` (GitHub Docs, "Personalizing GitHub Codespaces for your account", Dotfiles).
dotbot's `install` is a shim that checks out the pinned dotbot (usually a submodule) and runs it, so `git clone URL && cd dotfiles && ./install` is the whole procedure (dotbot README).
chezmoi's `init --apply` and `--one-shot` are above; yadm's `clone` offers to run `bootstrap`; the Atlassian recipe ends with `curl -Lks http://bit.do/cfg-install | /bin/bash`, which is plain HTTP, ignores certificate errors (`-k`), and pipes the result to a shell.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Permission bits git stores for a regular file | `0644` or `0755` only; symlinks are mode `120000` | `gitformat-index`; lab `bare.sh modes` (git 2.55.0): index modes `100644`, `100755`, `120000` |
| Checked-out mode of a `0600` committed file | `0644` under umask `022`, `0600` under umask `077`; a `0755` entry gives `0755` or `0700` | lab `bare.sh modes`, macOS 27.3, 2026-11-28 |
| Modes chezmoi can represent | files `0644 0755 0600 0700 0444 0555 0400 0500`; directories `0755 0700 0500` | chezmoi design FAQ (as of 2026-11) |
| Minimum symlinks a lookup must follow | 8 (`{_POSIX_SYMLOOP_MAX}`) | POSIX.1-2024 XBD `limits.h` |
| Symlinks followed on this machine | macOS 32, a chain of 33 fails with `ELOOP`; Linux 40, a chain of 41 fails (glibc `getconf SYMLOOP_MAX` prints `undefined`) | `getconf SYMLOOP_MAX` and a chain test, macOS 27.3 and the shell matrix's Debian 13 image, 2026-11-28 |
| Minimum bytes in a symlink | 255 (`{_POSIX_SYMLINK_MAX}`) | POSIX.1-2024 XBD `limits.h` |
| Missing-link reads during a swap, `rename(2)` method | 0 of 1,261,759 (and 0 of about 1.75 and 1.84 million in two earlier runs) | lab `swap.c race rename`, macOS 27.3 arm64, 20000 swaps |
| Missing-link reads during a swap, `unlink` then `symlink` | 483,985 of 767,640 (63 percent; 66 and 65 percent in two earlier runs) | lab `swap.c race unlink`, same machine |
| Cost of the lab's shell symlink farm, 300 files in 30 directories | first run 4.41 s under bash 5.3.15 and 3.39 s under dash 0.5.13.5; a no-op re-run 1.67 s and 1.16 s (about 5.6 ms and 3.9 ms per entry) | `/usr/bin/time -p` around `farm.sh`, one run each, macOS 27.3 arm64; the cost is forks per entry (`readlink`, `ln`, `mkdir`), not an algorithm |
| Lab test count | 33 tests, all passing under bash 5.3.15, bash 3.2.57, dash 0.5.13.5, zsh 5.9, `zsh --emulate sh`, ksh93u+ 2012-08-01 | `bats` 1.14.0 on this machine, 2026-11-28 |

## Portability

Legend: **L** = asserted by the lab on this machine (macOS 27.3, arm64); **S** = required by POSIX.1-2024 and asserted by the lab's per-family test, to be confirmed by the integrator's matrix; **M** = measured by the vault's shell matrix (macOS host, Alpine 3.22, Debian 13; 2026-10-25 and 2026-10-26).

### The scripts and the wrapper function, by shell

| Shell | Lab scripts (`farm.sh`, `apply.sh`, `bare.sh`, `wrapper.sh`) run | Unquoted `$@` in a forwarding function |
|---|---|---|
| POSIX sh | S: written to the POSIX subset (`getopts`, `case`, `${v#pat}`, `read -r`, `$(...)`) | S: re-splits and re-globs (XCU 2.5.2: each non-empty field "shall be further split") |
| macOS bash 3.2.57 | L: passes | L: re-splits and globs |
| bash 5.3.15 | L: passes | L: re-splits and globs |
| zsh 5.9, native | L: passes | L: does not split or glob; a two-word message stays one argument |
| zsh 5.9, `--emulate sh` | L: passes | L: re-splits and globs |
| dash 0.5.13.5 | L: passes | L: re-splits and globs |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | L: passes | L: re-splits and globs |
| mksh, yash, posh, BusyBox ash | S: the lab asserts the split for these families; the matrix decides | S: as POSIX |

### Shell syntax that shared dotfiles trip over (from the shell matrix)

| Behavior | Shells | Rule for a dotfile shared across machines |
|---|---|---|
| `export PATH=~/bin:~root/bin` | M: bash outside POSIX mode expands both tildes; bash in POSIX mode does not expand the operand (3.2 and 4.4 still expand the part after `:`); mksh expands only the first; posh never expands tildes in `export` arguments | write `$HOME/bin`, never `~/bin`, in an `export` operand |
| Tilde with `HOME` unset | M: bash and ksh93u+m fall back to the passwd entry; dash, posh, BusyBox ash, mksh, and yash keep a literal `~`; macOS ksh93u+ 2012 returns the login name | a bootstrap that may run under cron or a service manager must set `HOME` itself |
| `export x=$v` with `v="a b"` | M: posh 0.14.1 does not treat `export` and `readonly` as declaration utilities, so it field-splits and exports `x=a` plus a variable named `b` | quote the value: `export x="$v"` |
| `alias` | M: posh 0.14.1 has no `alias` or `unalias`; mksh prints the "not found" text of `alias NAME` on stdout with status 1 | guard with `command -v alias >/dev/null 2>&1`; prefer a function for a wrapper |
| `$'...'` quoting | M: dash 0.5.12 and posh 0.14.1 do not support it | do not use `$'\e'` in a file that `sh` may read |
| Unquoted parameter expansion | M: native zsh does not field split; `zsh --emulate sh` does | never rely on either behavior; quote every expansion |

### Utilities

| Utility behavior | POSIX | GNU | BSD and macOS | BusyBox | uutils |
|---|---|---|---|---|---|
| `ln -sf NEW LINK` where `LINK` is a link to a directory creates `LINK/NEW` | S: second synopsis when the final operand names an existing directory; L on macOS | same, per the `ln.c` comment | same, per `ln(1)`: "Without the -h option, this would instead leave foo pointing to bar and inside foo create a new symlink baz pointing to itself" | same, `is_directory(..., followlinks)` in `ln.c` | not checked |
| `ln -n` replaces a link to a directory | not in POSIX (`ln [-fs] [-L\|-P]`) | `-n`, `--no-dereference` | `-n` (same as `-h`), non-standard; L on macOS | `-n` in the option string | `-n` declared in `ln.rs` |
| `mv -T`, rename the destination name itself | not in POSIX | `-T`, `--no-target-directory` | not available: macOS rejects `-T` (measured); use `-h` | `T` in `mv.c` | `-T` declared in `mv.rs` |
| `mv -h`, do not follow a destination link to a directory | not in POSIX | not available (`mv.c` option string `bfint:uvS:TZ`); use `-T` | `-h`; L on macOS | not available (`mv.c` option string `finTt:v`); use `-T` | not declared in `mv.rs`; use `-T` |
| `mv SRC LINK` onto a link to a directory moves into the directory | S: "a symbolic link referring to an existing directory" is a directory; L on macOS | same | same | S, matrix pending | not checked |
| `readlink FILE` | S: in POSIX.1-2024 | present | present; L | present | not checked |
| `cksum` prints CRC and size | S | present | present; L | present | not checked |
| `ls -ld` mode column | S for the ten-character mode | ten characters | L: macOS appends `@` when extended attributes are present, so slice the first ten characters | not checked | not checked |

## Worked example

The lab is [lab](../labs/21-dotfiles-managers/).
It contains `farm.sh` (a symlink farm with Stow's plan-then-execute split), `apply.sh` (a copy-based applier with attribute-decoded names and a drift record), `bare.sh` (the git mechanics behind bare-repository managers), `wrapper.sh` (the forwarding-function trap), `swap.c` (replacing a symlink), and `dotfiles-managers.bats` (33 tests).

The link text rule from `farm.sh`, verbatim:

```sh
# updirs REL: print one "../" per directory component of REL (a/b/c prints ../../).
updirs() {
  u_rest=$1
  u_out=
  while :; do
    case $u_rest in
      */*)
        u_rest=${u_rest%/*}
        u_out=$u_out../
        ;;
      *) break ;;
    esac
  done
  printf '%s' "$u_out"
}

# link_text PKG REL: the relative symlink text that Stow would install for REL.
link_text() {
  lt_up=$(updirs "$2")
  printf '%s%s/%s/%s' "$lt_up" "$stow_rel" "$1" "$2"
}
```

Output captured on 2026-11-28 (macOS 27.3 arm64, bash 5.3.15, git 2.55.0) from `farm.sh dotfiles . vim git` run in a scratch home with a pre-existing `.gitconfig`, then again after removing it, then a third time:

```text
LINK .config/vim/vimrc
LINK .vimrc
CONFLICT .gitconfig: a regular file is in the way
farm: 1 conflict(s), nothing was changed
exit=1
.gitconfig dotfiles
LINK .config/vim/vimrc
LINK .vimrc
LINK .gitconfig
exit=0
.config/vim/vimrc -> ../../dotfiles/vim/.config/vim/vimrc
.vimrc -> dotfiles/vim/.vimrc
SKIP .config/vim/vimrc
SKIP .vimrc
SKIP .gitconfig
```

The first run prints the plan, reports the conflict, and the directory listing afterward (`.gitconfig dotfiles`) shows that no link was made even for the two entries that had no conflict.
The `LINK` lines in a refused run are the plan, not actions taken.
The two readlinks show one `../` per directory level.

The copy-based applier over four runs of `apply.sh -s STATE SRC DEST`: a first apply, an immediate re-run, a hand edit of `.vimrc` plus a source change, and then the same run with `-f`:

```text
MKDIR .config 755
MKDIR .config/app 755
WRITE .config/app/conf 644
WRITE .vimrc 644
MKDIR .ssh 700
WRITE .ssh/config 600
changed=6 drift=0
exit=0
OK .config
OK .config/app
OK .config/app/conf
OK .vimrc
OK .ssh
OK .ssh/config
changed=0 drift=0
OK .config
OK .config/app
OK .config/app/conf
DRIFT .vimrc
OK .ssh
OK .ssh/config
changed=0 drift=1
exit=1
OK .config
OK .config/app
OK .config/app/conf
WRITE .vimrc 644
OK .ssh
OK .ssh/config
changed=1 drift=0
exit=0
drwx------ .ssh
-rw------- .ssh/config
```

The sources were `dot_vimrc`, `private_dot_ssh/private_config`, and `dot_config/app/conf`; the names decode to `.vimrc`, `.ssh/config` with mode `600` inside a `700` directory, and `.config/app/conf`.
The second run changes nothing and the third refuses to overwrite a hand-edited `.vimrc`.

The forwarding-function trap, the two functions from `wrapper.sh`, verbatim:

```sh
cfg_good() {
  "$probe" --git-dir=/home/u/.cfg --work-tree=/home/u "$@"
}

cfg_bad() {
  # shellcheck disable=SC2068 # the unquoted expansion is the defect this probe demonstrates
  "$probe" --git-dir=/home/u/.cfg --work-tree=/home/u $@
}
```

Called as `wrapper.sh showargs.sh bad commit -m 'two words'`, bash 5.3.15, bash 3.2.57, dash, ksh93u+, and `zsh --emulate sh` print six arguments, with `<two>` and `<words>` separate; native zsh and every `good` call print five, with `<two words>` intact.
With `'*'` in a directory holding `a.txt` and `b.txt`, the `bad` form passes the two file names in split shells and the literal `*` in native zsh.

The race, simplified excerpt from `swap.c`; the parent's loop:

```c
for (long i = 0; i < swaps; i++) {
  const char *want = (i % 2 == 0) ? "b" : "a";
  if (use_rename) {
    (void)unlink(tmp);
    if (symlink(want, tmp) < 0 || rename(tmp, cur) < 0) { perror("swap"); break; }
  } else if (unlink(cur) < 0 || symlink(want, cur) < 0) {
    perror("swap"); break;
  }
}
```

and the captured output (`swap race rename DIR 20000`, then `swap race unlink DIR 20000`):

```text
mode=rename swaps=20000 reads=1261759 missing=0 other=0
mode=unlink swaps=20000 reads=767640 missing=483985 other=0
```

The `bats` test for the `rename` mode asserts `missing=0` and `reads > 0`; the `unlink` mode test asserts only that it runs and reports `other=0`, because the size of the gap is a scheduling accident.

## Pitfalls

> [!warning] Adopt and force replace your edits without a backup
> Trigger: a new machine already has `~/.vimrc`, and you run `stow --adopt`, or the bare-repository `checkout -f`.
> Symptom: with `--adopt` the file "is moved to the same relative place within the package's installation image", so the repository copy is overwritten by the machine's copy (Stow manual, `--adopt`: "This behaviour is specifically intended to alter the contents of your stow directory"); with `checkout -f` the repository's copy overwrites the machine's, and the lab shows `vimrc-after-force set number` replacing `local settings`.
> Fix: use plain `stow` and `checkout` first, which refuse (the lab's `checkout-rc 1`); use `--adopt` only in a clean repository so `git diff` shows what changed, as the Stow manual suggests; back up before `-f`.

> [!warning] A folded directory link makes the application write into the repository
> Trigger: Stow folds `~/.config/app` into one link to `dotfiles/app/.config/app` (its default, "as few symlinks as possible").
> Symptom: caches, history, and sockets that the app creates under that directory appear in the repository as untracked files; the lab's test writes `cache.db` through the link and finds it in the package.
> Fix: `stow --no-folding` so only files are links, or ignore with `.stow-local-ignore`, or keep volatile state out of the config directory with the app's own setting.

> [!warning] A 0600 secret comes back as 0644
> Trigger: a bare-repository or yadm checkout of a repository that tracks `.ssh/config` or a token file.
> Symptom: git stores `100644`, so a clone under umask `022` produces `-rw-r--r--` and `ssh` may refuse the file (the lab: `clone022 secret -rw-r--r--`, `clone077 secret -rw-------`); chezmoi's FAQ gives the same reason for not using symlinks for private files.
> Fix: rely on `private_` (chezmoi), `yadm perms`, or an explicit `chmod` in a post-step, and test the mode after a fresh clone, never on the machine where the file was created.

> [!warning] The forwarding wrapper with an unquoted at-sign
> Trigger: the Atlassian page defines `function config { /usr/bin/git --git-dir=$HOME/.cfg/ --work-tree=$HOME $@ }` for bootstrap, and people keep it as their daily command.
> Symptom: `config commit -m "Add vimrc"` reaches git as `commit -m Add vimrc` in bash, dash, and every other POSIX shell, and git treats `vimrc` as a pathspec; a `*` in an argument is replaced by file names; the same function in native zsh works, so the bug survives on the author's machine and breaks on the server.
> Fix: forward `"$@"`, or define `alias config='git --git-dir=$HOME/.cfg/ --work-tree=$HOME'` (single-quoted), which has no forwarding step; the lab's `wrapper.sh` asserts both behaviors per shell family.

> [!warning] `ln -sf` and `mv` into a link to a directory
> Trigger: a re-apply script runs `ln -sf "$new" "$HOME/.config"` where `.config` is already a link to a directory, or `mv tmp current`.
> Symptom: the new link is created inside the old target (`real/new`), the old link is untouched, and the script exits 0.
> Fix: `ln -sfn` (GNU, BSD, BusyBox, uutils), or create a temporary link and `mv -T` it (GNU, BusyBox) or `mv -h` it (BSD, macOS) into place, which is a single `rename(2)` (see [[cp-mv-and-Rename-Semantics]]).

> [!warning] The editor that saves by rename detaches the link
> Trigger: a symlinked `~/.vimrc` edited by any program that writes a temp file and renames it.
> Symptom: `~/.vimrc` is now a regular file, the repository file is stale, and nothing reports it; the lab test `a tool that saves by writing a temp file and renaming it detaches a symlinked config from the repository` reproduces it with `mv`.
> Fix: have the apply step detect "was a link, is now a file" and report it (the lab's `farm.sh` classes it as a conflict on the next run), edit through the repository path, or use a copy-based manager whose drift check is designed for this.

> [!warning] `git init` in the home directory
> Trigger: `cd ~ && git init`, the quickest way to version dotfiles.
> Symptom: every `git` call below `~` that finds no closer repository finds this one, so `git status` in `~/Downloads` lists your whole home directory and prompt scripts slow down by an `lstat()` of everything (`status.showUntrackedFiles` documentation); the lab's `naive found-at-home`.
> Fix: a separate git directory (`~/.cfg` or yadm's), `status.showUntrackedFiles no`, and `GIT_CEILING_DIRECTORIES` where discovery must stop.

> [!warning] The recipe's backup one-liner fails on nested files
> Trigger: the recipe's `config checkout 2>&1 | egrep "\s+\." | awk {'print $1'} | xargs -I{} mv {} .config-backup/{}` on a machine that already has `.config/app/conf`.
> Symptom: `mv .config/app/conf .config-backup/.config/app/conf` fails because `mv` does not create the destination's parent directories, the `checkout` then fails again, and the script ends half-done; top-level files such as `.vimrc` move fine, so the one-liner passes a quick test (the lab's `mv does not create the destination's parent directories` test).
> Fix: `mkdir -p "$(dirname "$dest")"` before each move, or use `rsync -R` or `cp --parents`-style copies, and do not parse human-readable `git` diagnostics; list the colliding paths with `git ls-tree -r --name-only HEAD` and test each.

> [!warning] `exact_` deletes what it does not know about
> Trigger: marking a source directory `exact_` (for example `exact_dot_config`).
> Symptom: chezmoi removes "anything not managed by chezmoi" in that target directory (chezmoi attributes table), including data an application created.
> Fix: use `exact_` only for directories that the manager fully owns, such as `~/.config/zsh/functions`, never for `~/.config`.

> [!warning] A script that is not idempotent
> Trigger: a `run_` script or an rcm hook that appends to a file or runs `brew install` without checking.
> Symptom: every `chezmoi apply` or `rcup` repeats the action; `run_once_` and `run_onchange_` only hide it until the content changes or the state is cleared.
> Fix: make each script idempotent (chezmoi guide: "All scripts should be idempotent"; `rcup(1)`: hooks "must be idempotent"; dotbot README: "bootstrap configurations should be idempotent") and see [[Idempotent-Scripts]] and [[Dry-Run-and-Apply]].

> [!warning] Moving the stow directory
> Trigger: relocating `~/dotfiles` after stowing.
> Symptom: the relative links no longer resolve; because ownership is inferred from the link text (`find_stowed_path`), reading `stow_node` says the next stow reports "existing target is not owned by stow" for each old link rather than repairing it (read from the code, not run here).
> Fix: unstow before moving and restow after, or keep the repository at a fixed path as the user's own `dotfiles-nix` does by enforcing `ic.dotfilesDir` (see [[13-Agentic-AI/Agentic-Harness/components/dotfiles-nix|dotfiles-nix]]).

## Security and robustness

A dotfiles repository is code that runs as you at every login, so whoever can push to it, or whoever can alter what you clone, has a shell as you.
The managers differ only in how much more than shell startup files they execute: `run_` scripts and `before_`/`after_` scripts in chezmoi, `hooks/pre-up` and `post-up` and a POSIX-shell `rcrc` in rcm, `shell:` entries in dotbot, `bootstrap` in yadm, and the first of `install.sh`, `bootstrap`, `setup`, and so on in Codespaces, which runs automatically for every new codespace.
Rules that follow:

- Pin what you apply: clone a tag or a commit you reviewed, not a branch tip, on a new machine; `chezmoi init --apply user/repo` is "clone and run the author's scripts".
- Never pipe a bootstrap into a shell over plain HTTP; the Atlassian one-liner uses `http://` and `curl -k`, which gives an on-path attacker a shell.
- Keep secrets out of history: a committed secret stays in every clone; use a password manager lookup in a template, `age` or `gpg` encryption (chezmoi `encrypted_`, yadm `encrypt`), and a pre-commit scan; use obviously invalid placeholders in examples.
- Create private files private from the first byte: write them through a temp file made under `umask 077` in the destination directory and `rename(2)` it, as `apply.sh` does, so there is no moment of `0644` and no half-written file; set `core.sharedrepository`/`--shared=0600` for the repository itself as yadm does.
- Make the plan safe before it is run: detect every conflict before the first change (Stow 2.0), support `-n`, and treat any write through a symlinked ancestor as a conflict, which the lab's `farm.sh` does and Stow does by unfolding or refusing.
- Treat the git directory as a trust boundary: do not leave a repository in a directory other users can write (`safe.directory`, CVE-2022-24765, [[Git-Expert-Config]]), and bound discovery with `GIT_CEILING_DIRECTORIES`.
- Do not parse diagnostics: the Atlassian backup step depends on the text of a `git checkout` error; use plumbing (`git ls-tree`, `git diff --name-only`) and exit statuses.
- Make writes atomic and local to the filesystem: temp file and destination in one directory, because `rename(2)` fails with `EXDEV` across mount points.
- Preserve the exit status: a manager run from a provisioning script must fail the script on drift or conflict; the lab's scripts exit `1` and print the reason.

## The principal's view

The decision is not which tool is nicest but which failure you want to be loud.

- One person, a few machines that differ little, no secrets in config: a symlink farm (Stow or rcm) over a plain git repository.
  The repository is the live config, edits are instant, and the failure mode (an app writing into the repo, an editor detaching a link) is visible to `git status`.
  Downside: no permissions, no templates, no encryption, and your own scripts for everything else.
- One person, many machines that differ (macOS and Linux, work and home), some private files: chezmoi, or yadm if you want git semantics and are happy with `##` alternates.
  The cost is a second representation (source state versus target) and a state record, and the benefit is that variation and secrets become first-class instead of branches and merge conflicts.
- Whole-environment reproducibility (packages, services, config) on a few machines: Nix with home-manager, the next note.
  The user's own `dotfiles-nix` uses a hybrid: Nix declares packages and system settings, and app configs are linked with `mkOutOfStoreSymlink` so they point at the git checkout and can be edited without a rebuild; the price is an absolute path, which is why the checkout location is an enforced invariant there (see [[13-Agentic-AI/Agentic-Harness/components/dotfiles-nix|dotfiles-nix]]).
- A fleet, shared accounts, or anything outside `$HOME`: not a dotfiles manager.
  chezmoi's own FAQ says to use Puppet, Chef, Ansible, or Salt once your needs "extend beyond modifying a handful of files outside your target system".

Trade-offs to state out loud: symlinks give live editing and take away permissions and templating; copies give both and add a drift problem you must monitor; git-in-place gives you git for free and gives you git's mode model and discovery behavior.
Never run an apply from a shell startup file: it makes every new shell a writer, hides failures, and races with itself when two terminals open together; apply explicitly, and keep the startup files read-only data (see [[Startup-File-Decision-Table]]).
Writing your own manager is reasonable for about a hundred lines, which is what the lab's models are; beyond that the fork-per-entry cost (the measured 1.2 to 1.7 s no-op re-run for 300 files) and the edge cases in this note (folding, ownership, drift, `EXDEV`, quoting) are exactly what the established tools have already paid for, so adopt rather than extend.
If you do write one, copy the three non-negotiables from Stow: decide everything before changing anything, infer or record ownership so you never touch what you did not create, and make a second run a no-op.

## Interview questions

> [!question] L5: You run `ln -sf ~/dotfiles/zsh ~/.config/zsh` and `~/.config/zsh` is already a symlink to the old directory; what happens, and how do you replace the link?
>
> > [!success]- Answer
> > The second run creates the new link inside the old target directory, because POSIX `ln` uses its second form when the final operand names an existing directory and a symlink to a directory names one.
> > `~/.config/zsh` still points to the old directory, and `ls` shows a surprising link inside it.
> > Use `ln -sfn` (GNU, BSD, BusyBox, uutils), or create a temporary link and `rename(2)` it into place with `mv -T` (GNU, BusyBox) or `mv -h` (BSD, macOS).
> >
> > Follow-up: why is `ln -sf` not atomic even when `-n` is given?

> [!question] L5: You commit `~/.ssh/config` with mode `0600` and clone the repository on a new machine; what mode do you get, and why?
>
> > [!success]- Answer
> > Git records only `100644` or `100755` for a regular file, so the `0600` is lost at commit time.
> > Checkout creates the file as `0666` or `0777` filtered by the umask, which is `0644` under `022`.
> > Fix it in the manager (`private_` in chezmoi, `yadm perms`) or in a post-checkout step, and test on a fresh clone.
> >
> > Follow-up: which bits does a symlink's mode carry on Linux, and does it matter?

> [!question] L5: Predict the output of `fwd() { showargs --git-dir=X $@; }` followed by `fwd commit -m 'two words'`; how many arguments does `showargs` print in bash, and in native zsh?
>
> > [!success]- Answer
> > Bash and every other POSIX shell print `5 args: <--git-dir=X> <commit> <-m> <two> <words>`, with `two` and `words` split into separate arguments.
> > Native zsh prints `4 args: <--git-dir=X> <commit> <-m> <two words>`, because zsh does not field split unquoted parameter expansions unless `SH_WORD_SPLIT` is set.
> > `zsh --emulate sh` splits like bash.
> > The fix is `"$@"`, which keeps `two words` as one argument everywhere.
> >
> > Follow-up: what else does the unquoted form do to an argument that contains `*`?

> [!question] L6: Why does Stow 2.x print conflicts and exit without changing anything instead of stowing what it can, and what went wrong with the old single-phase behavior?
>
> > [!success]- Answer
> > Stow scans first and executes second, so a conflict found on the fortieth entry cannot leave the first thirty-nine linked (Stow manual, "Deferred Operation").
> > Before 2.0 a conflict could abort mid-run and leave the target tree partially stowed, which then needed a manual unstow to get back to a known state.
> > The plan phase is also what makes `-n` honest: the dry run and the real run share the same plan.
> >
> > Follow-up: what does Stow do when two packages both want `~/.config/app` as a directory?

> [!question] L6: Compare a symlink farm with a render-and-copy manager for a laptop, a work Linux box, and a container; what does each give up?
>
> > [!success]- Answer
> > A symlink farm gives live editing and a single source of truth, and gives up permissions (git stores `644`/`755`), templates, encrypted files, and any protection from an app or editor writing through or replacing the link.
> > A copy-based manager gives modes, per-machine rendering, and decrypted secrets, and gives up live editing (you edit the source and apply) and needs a record of what it wrote so it can tell your edit from a stale file.
> > For a container, a copy with `--one-shot` style install-and-forget is simplest because there is no repository left to link to.
> >
> > Follow-up: how does the manager tell your local edit from a source change?

> [!question] L6: Debug this script: the recipe's bootstrap `mkdir -p .config-backup; config checkout 2>&1 | egrep "\s+\." | awk {'print $1'} | xargs -I{} mv {} .config-backup/{}` works on a laptop with `.bashrc` and fails on a server with `.config/nvim/init.lua`; why?
>
> > [!success]- Answer
> > For `.bashrc` the command is `mv .bashrc .config-backup/.bashrc`, which works.
> > For `.config/nvim/init.lua` it is `mv .config/nvim/init.lua .config-backup/.config/nvim/init.lua`, and `mv` never creates the destination's parent directories, so it fails and the second `checkout` fails the same way as the first.
> > It also parses a human-readable error message, depends on `\s` in `egrep`, and creates `.config-backup` in whatever the current directory is, which may not be `$HOME`.
> > A robust version lists the colliding paths from the repository (`git ls-tree -r --name-only`), tests each against `$HOME`, and moves with `mkdir -p` first.
> >
> > Follow-up: what does `checkout -f` do instead, and why is it worse?

> [!question] L6: `chezmoi apply` is run twice with no source changes; what should the second run do, and how does the lab's `apply.sh` guarantee it?
>
> > [!success]- Answer
> > It should change nothing: no writes, no new inode, exit `0`.
> > `apply.sh` compares the CRC and size of the source to the destination and only writes when they differ and the destination still matches the recorded checksum, so the second run prints `OK` per target and `changed=0 drift=0`.
> > It also keeps every inode, which the test asserts, because an unnecessary rewrite would restart every program that watches the file.
> >
> > Follow-up: what does it do when the destination was edited by hand and the source also changed?

> [!question] L7+: Design the apply step for five machines with secrets and a Windows laptop; what are the decisions and the failure modes?
>
> > [!success]- Answer
> > Use a render-and-copy manager (chezmoi) because Windows symlinks are not always permitted, modes must be explicit, and secrets must be decrypted per machine (chezmoi design FAQ).
> > Keep secrets as `encrypted_` entries or password-manager template lookups, never plaintext in history, and bootstrap the decryption key out of band.
> > Decide per-machine variation as data (a config file read by templates) plus `.chezmoiignore` for whole files, and keep scripts few and idempotent.
> > Failure modes: drift in files that apps rewrite, a template that renders differently on a machine you cannot see, a script that is not idempotent, and a bootstrap that trusts a mutable branch.
> > Detect them with `diff` and dry-run in CI, and pin the revision a new machine applies.
> >
> > Follow-up: what would make you pick Nix home-manager instead?

> [!question] L7+: Is it possible to replace a symlink atomically from portable shell, and what do you give up?
>
> > [!success]- Answer
> > Only with a rename: create the new link under a temporary name in the same directory with `ln -s`, then `rename(2)` it over the old name, which keeps the name visible at every instant (POSIX `rename`, `rename(2)`).
> > POSIX `mv` cannot express that when the old name is a link to a directory, because it would move into it; use `mv -T` (GNU, BusyBox, uutils), `mv -h` (BSD, macOS), or a tiny C or `perl -e 'rename'` helper.
> > Without that, `ln -sfn` is `unlink` plus `symlink`, and the lab measured a reader finding no link on 483,985 of 767,640 reads during 20000 swaps, against 0 with `rename`.
> >
> > Follow-up: where must the temporary link live, and why?

> [!question] L7+: What is the threat model of `chezmoi init --apply someone/dotfiles` on a work machine, and how do you reduce it?
>
> > [!success]- Answer
> > It clones a repository you do not control and runs `apply`, which writes files into your home directory and executes any `run_` scripts, so it is arbitrary code execution as you, including `.zshrc` that will run at the next login.
> > Reduce it by reading the diff first (`chezmoi diff`, `-n`), pinning a tag or commit, not using `--one-shot` outside a throwaway container, and keeping the repository's own scripts out of the apply path for untrusted sources.
> > The same applies to Codespaces' `install.sh`, rcm hooks, dotbot `shell:` entries, and yadm `bootstrap`.
> >
> > Follow-up: why does `GIT_CEILING_DIRECTORIES` or a bare repository matter for the repository you cloned into?

## Related

Prerequisites: [[atuin]]

Next: [[Nix-home-manager]]

See also: [[13-Agentic-AI/Agentic-Harness/components/dotfiles-nix|dotfiles-nix]], [[Git-Expert-Config]], [[Startup-File-Decision-Table]], [[PATH-Management-and-path_helper]], [[cp-mv-and-Rename-Semantics]], [[Atomic-Rename-and-fsync]], [[Atomic-Writes]], [[Idempotent-Scripts]], [[Dry-Run-and-Apply]], [[Inodes-and-Links]], [[Path-Resolution-and-Symlink-Races]], [[Permissions-umask-and-Special-Bits]], [[Special-Parameters]], [[Field-Splitting-and-IFS]]

Across the vault: [[Dotfiles-Nix-Direnv-Mise-and-Devcontainers]].

## Further reading

- GNU Stow manual and source (`doc/stow.texi`, `lib/Stow.pm.in`, `NEWS`): the tree folding and unfolding rules, the two-phase plan, and the ignore-list semantics, all in the code that defines them.
- chezmoi, "Source state attributes", "Concepts", the design FAQ, and "Use scripts to perform actions": the attribute grammar, the three states, and the explicit argument against symlinks and for filename-encoded metadata.
- yadm `yadm` script and `yadm.1`: the complete bare-repository recipe as shipped code (`configure_repo`, private directories, alternates, encryption).
- Atlassian, "The best way to store your dotfiles: A bare Git repository": the original recipe, including the parts this note warns about.
- rcm `rcup(1)` and `rcrc(5)`: host and tag directories, the algorithm, and idempotent hooks.
- dotbot README: the declarative-link model and its idempotency rule.
- POSIX.1-2024 XCU `ln`, `mv`, `readlink`, `cksum`, and 2.5.2 Special Parameters; XSH `rename`, `symlink`; XBD `limits.h`: the standard behaviors the lab relies on, including the `ln` rationale about `-f`.
- `rename(2)` and `symlink(7)` (Linux man-pages): atomic replacement, `EXDEV`, and symlink ownership.
- `git(1)`, `git-config(1)`, and `gitformat-index`: `GIT_DIR`, `GIT_WORK_TREE`, `GIT_CEILING_DIRECTORIES`, `core.worktree`, `status.showUntrackedFiles`, and the stored mode bits.
- NVD, CVE-2022-24765: why upward repository discovery is a security boundary.
- XDG Base Directory Specification: where state and config belong.
- GitHub Docs, "Personalizing GitHub Codespaces for your account": the dotfiles bootstrap search order.
- coreutils `src/ln.c` and `src/mv.c`, BusyBox `coreutils/ln.c` and `mv.c`, uutils `ln.rs` and `mv.rs`, FreeBSD `ln(1)` and `mv(1)`: how each implementation spells "do not follow the destination link".
