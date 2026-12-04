---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.debian.org/doc/debian-policy/ch-maintainerscripts.html"
  - "https://www.debian.org/doc/debian-policy/ch-files.html"
  - "https://www.debian.org/doc/debian-policy/ch-opersys.html"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/src/main/script.c"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/src/main/configure.c"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/src/main/unpack.c"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/src/main/remove.c"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/src/main/main.h"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/lib/dpkg/subproc.c"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/lib/dpkg/command.c"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/lib/dpkg/dpkg.h"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/src/dpkg-maintscript-helper.sh"
  - "https://manpages.debian.org/unstable/dpkg-dev/deb-postinst.5.en.html"
  - "https://manpages.debian.org/unstable/dpkg-dev/deb-conffiles.5.en.html"
  - "https://manpages.debian.org/unstable/dpkg-dev/deb-triggers.5.en.html"
  - "https://manpages.debian.org/unstable/dpkg/dpkg.1.en.html"
  - "https://manpages.debian.org/unstable/dpkg/dpkg-deb.1.en.html"
  - "https://manpages.debian.org/unstable/dpkg/dpkg-maintscript-helper.1.en.html"
  - "https://manpages.debian.org/unstable/dpkg/update-alternatives.1.en.html"
  - "https://manpages.debian.org/unstable/dpkg/dpkg-divert.1.en.html"
  - "https://manpages.debian.org/unstable/debhelper/debhelper.7.en.html"
  - "https://manpages.debian.org/unstable/debhelper/dh_installdeb.1.en.html"
  - "https://manpages.debian.org/unstable/debhelper/dh_installsystemd.1.en.html"
  - "https://raw.githubusercontent.com/Debian/debhelper/master/autoscripts/postinst-systemd-restart"
  - "https://raw.githubusercontent.com/Debian/debhelper/master/autoscripts/postrm-systemd"
  - "https://raw.githubusercontent.com/Debian/debhelper/master/autoscripts/postrm-debconf"
  - "https://manpages.debian.org/unstable/debconf-doc/debconf-devel.7.en.html"
  - "https://manpages.debian.org/unstable/init-system-helpers/invoke-rc.d.8.en.html"
  - "https://lintian.debian.org/tags/maintainer-script-ignores-errors"
  - "https://lintian.debian.org/tags/maintainer-script-lacks-debhelper-token"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2017-9525"
  - "https://nvd.nist.gov/vuln/detail/CVE-2008-5366"
  - "https://nvd.nist.gov/vuln/detail/CVE-2016-9774"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/lib/dpkg/db-ctrl-format.c"
  - "https://raw.githubusercontent.com/guillemj/dpkg/main/lib/dpkg/dpkg-db.h"
  - "https://manpages.debian.org/trixie/dpkg/dpkg.1.en.html"
  - "https://lintian.debian.org/tags/maintainer-script-without-set-e"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://discourse.ubuntu.com/t/questing-quokka-release-notes/59220"
---

# Debian Maintainer Scripts

> [!summary] Claim
> A Debian package's `preinst`, `postinst`, `prerm`, and `postrm` are root-run shell programs that `dpkg` calls through a fixed protocol of action words and version arguments, so a correct script is one that is idempotent, handles every documented call, and returns an honest exit status, not one that merely works on the happy path.

Part of [Build, Packaging, and Bootstrap](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `dpkg` forks, optionally `chroot`s, `chdir`s to `/`, and `execvp`s each script with an action word in `$1` and versions in `$2` and `$3`; a nonzero exit selects an `abort-*` or `failed-*` unwind call (Debian Policy 4.7.4.1, 6.5 to 6.8; dpkg `src/main/script.c`, `maintscript_exec`).
- Rule: start with `set -e`, make every action idempotent, accept every documented `$1` and reject the rest, rely only on essential packages in `postrm`, and end with `exit 0`.
- Trap: `set -e` is off inside `if` conditions and non-final AND-OR parts, the last command's status becomes the script's status, and `|| true` hides real failures; the failing script leaves the package `half-configured` and no unwind happens after `postinst configure`.
- Portability fact: Policy lets a `#!/bin/sh` script assume POSIX.1-2017 plus `echo -n`, `test -a` and `-o`, `local`, numeric `kill` and `trap` signals; `/bin/sh` on macOS (bash 3.2 in POSIX mode) prints `-n x` for `echo -n x`, measured 2026-11-28.
- When not to use it: do not hand-write a script for something `dpkg` can declare (conffiles, `remove-on-upgrade`, triggers, systemd units through `debhelper`, `dpkg-maintscript-helper`); for a generic cross-OS installer see [[Installer-Script-Design]].

## Mental model

```mermaid
flowchart TD
  A["dpkg --install new.deb<br/>old version installed"] --> B["old prerm upgrade NEW"]
  B -->|fails| B2["new prerm failed-upgrade OLD NEW"]
  B2 -->|fails| U1["unwind: old postinst abort-upgrade NEW<br/>old version stays installed"]
  B -->|ok| C["new preinst upgrade OLD NEW"]
  B2 -->|ok| C
  C -->|fails| U2["unwind: new postrm abort-upgrade OLD NEW<br/>then old postinst abort-upgrade NEW"]
  C -->|ok| D["unpack new files as .dpkg-new, rename into place<br/>old postrm upgrade NEW"]
  D -->|fails| D2["new postrm failed-upgrade OLD NEW"]
  D -->|ok| E["point of no return<br/>old-only files removed<br/>new scripts replace old<br/>status: unpacked"]
  D2 -->|ok| E
  E --> F["conffiles: .dpkg-new vs on-disk vs old hash<br/>postinst configure OLD"]
  F -->|fails| G["half-configured<br/>no unwind, retry with dpkg --configure"]
  F -->|ok| H["installed"]
```

Every arrow label is an actual call with an exact argument list.
The upper part of the diagram is reversible: while the flow is above the point of no return, a failure calls scripts of the old and new versions in reverse order so the old version ends up `installed` again.
Below the point of no return nothing is undone, and the only recovery is a successful re-run of `postinst configure`, which is why Policy makes idempotency a requirement and not a courtesy (Policy 6.2).
The same shape repeats for removal (`prerm remove`, delete files, `postrm remove`, then `postrm purge`), with `postinst abort-remove` as the single unwind.

## How it works

### 1. What a maintainer script is

A `.deb` carries a control archive next to its data archive.
The members `preinst`, `postinst`, `prerm`, and `postrm` are the maintainer scripts; `config` and `templates` belong to `debconf`, `conffiles` and `triggers` are declarative (see the sections below).
`dpkg-deb --control ARCHIVE [DIR]` extracts them into a directory, `DEBIAN` by default (dpkg-deb(1), `-e, --control`).
Policy 6.1 requires that they are "proper executable files", that a script starts with `#!`, that it is readable and executable by anyone, and that it is not world-writable.
Policy 10.4 adds that shell scripts "other than init.d scripts should almost certainly start with `set -e`" and that every script "should use `set -e` or check the exit status of every command".
Lintian reports a missing `-e` as `maintainer-script-ignores-errors` (warning) and an `-e` only on the `#!` line as `maintainer-script-without-set-e` (pedantic, because `sh /path/to/script` run by hand would not honor it) (lintian v2.144.0 tag pages, 2026-11-14).

### 2. How `dpkg` starts one script

`maintscript_exec` in `src/main/script.c` (dpkg git main, 1.23.13 UNRELEASED as of 2026-11-28) is the single place that runs a script.
In order:

1. The caller has already `stat`ed the file; a missing script (`ENOENT`) is not an error and reports "not run" with success (`vmaintscript_run_old`, `maintscript_run_new`).
2. If the action name starts with `abort-`, dpkg prints `executing SCRIPT for ACTION ...` first.
3. `setexecute` runs `chmod(path, 0755)` when `(st_mode & 0555) != 0555`, so a script shipped without execute bits is repaired and not rejected.
4. `subproc_fork` creates the child.
   The child sets `DPKG_MAINTSCRIPT_PACKAGE`, `DPKG_MAINTSCRIPT_PACKAGE_REFCOUNT`, `DPKG_MAINTSCRIPT_ARCH`, `DPKG_MAINTSCRIPT_NAME`, `DPKG_MAINTSCRIPT_DEBUG` and `DPKG_RUNNING_VERSION`.
5. `maintscript_pre_exec` handles the root.
   When the install root `instdir` is non-empty and `--force-script-chrootless` is not in force, it requires the admin directory to lie inside `instdir`, sets `DPKG_ADMINDIR` to the path inside the root and `DPKG_ROOT` to the empty string, and calls `chroot(instdir)`.
   With `--force-script-chrootless` it skips the `chroot` and leaves `DPKG_ROOT` set to `instdir`.
   Either way it then does `chdir("/")` (or `chdir(instdir)` when chrootless) "to give the maintainer script a saner environment".
6. With SELinux support, `setexecfilecon(filename, "dpkg_script_t")` sets the execution context (`maintscript_set_exec_context`).
7. `command_exec` calls `execvp(cmd->filename, argv)` (`lib/dpkg/command.c`), so the kernel reads the script's `#!` line and the interpreter is whatever the author named.
   `argv[0]` is the script's path inside the root, not the word `postinst`, which is why dpkg exports `DPKG_MAINTSCRIPT_NAME`.
8. The parent installs `SIG_IGN` for `SIGQUIT` and `SIGINT` (`signo_ignores` in `lib/dpkg/subproc.c`) after the fork, waits with `subproc_reap`, and restores the old dispositions.
   The child was forked before that, so a Ctrl-C kills the script while `dpkg` survives to run the unwind.

After a script returns, `post_script_tasks` runs `ensure_diversions()` and `trig_incorporate()`, which is how a `dpkg-trigger` call made inside a script reaches the trigger database.
`postinst` is special: `maintscript_postinst` postpones trigger incorporation until the package status is updated, "the effect is that a package can trigger itself" (`src/main/main.h`, comment above `maintscript_postinst`).

The environment variables and the release that introduced each (dpkg(1), ENVIRONMENT, Internal environment): `DPKG_RUNNING_VERSION` and `DPKG_MAINTSCRIPT_PACKAGE` 1.14.17, `DPKG_MAINTSCRIPT_ARCH` 1.15.4, `DPKG_MAINTSCRIPT_NAME` 1.15.7, `DPKG_MAINTSCRIPT_PACKAGE_REFCOUNT` 1.17.2, `DPKG_MAINTSCRIPT_DEBUG` 1.18.4, `DPKG_ROOT` 1.18.5, `DPKG_ADMINDIR` 1.16.0, `DPKG_FORCE` 1.19.5.
`PATH` is not reset: Policy 6.1 tells scripts not to reset it and not to prefix absolute paths to programs such as `ldconfig`, `start-stop-daemon`, and `update-rc.d`, whose presence in `PATH` dpkg checks before installing.

### 3. The call protocol

"old-" names the script of the installed version, "new-" the script of the package being installed (Policy 6.5).
dpkg runs old scripts from its stored copy of the installed package (`maintscript_run_old`) and new scripts from the unpacked control directory (`maintscript_run_new`).
The location of the stored copy is `/var/lib/dpkg/info/PACKAGE.SCRIPT` under the default admin directory, or `PACKAGE:ARCH.SCRIPT` for a `Multi-Arch: same` package (dpkg `lib/dpkg/db-ctrl-format.c`, `pkg_infodb_get_file`, with `DPKG_DB_INFO_DIR` "info" in `lib/dpkg/dpkg-db.h`; the default admin directory `/var/lib/dpkg` is from dpkg(1)).

| Script | Call | When |
|---|---|---|
| `preinst` | `install` | fresh install, no previous version (Policy 6.5, 6.6) |
| `preinst` | `install OLD NEW` | reinstall of a package in the `config-files` state, after `remove` but not `purge` (`unpack.c`, `oldversionstatus == PKG_STAT_CONFIGFILES`) |
| `preinst` | `upgrade OLD NEW` | upgrade or downgrade |
| `preinst` | `abort-upgrade NEW` | old script, unwinding a failed upgrade |
| `postinst` | `configure PREVIOUS` | after unpack; `PREVIOUS` is the last configured version, or an empty argument (Policy 6.7; `deferred_configure` passes `""` unless the version is informative) |
| `postinst` | `triggered "T1 T2"` | a trigger the package is interested in fired (deb-postinst(5)) |
| `postinst` | `abort-upgrade NEW`, `abort-remove`, `abort-remove in-favour PKG VER`, `abort-deconfigure in-favour PKG VER [removing PKG2 VER2]` | unwinds of the `prerm` calls |
| `prerm` | `remove` | before removal |
| `prerm` | `upgrade NEW` | old script during an upgrade |
| `prerm` | `failed-upgrade OLD NEW` | new script, when old `prerm upgrade` failed |
| `prerm` | `remove in-favour PKG VER`, `deconfigure in-favour PKG VER [removing PKG2 VER2]` | conflicts and `Breaks` with `--auto-deconfigure` |
| `postrm` | `remove`, `purge` | after files are removed; `purge` also after conffiles are removed |
| `postrm` | `upgrade NEW` | old script, after the new files are unpacked |
| `postrm` | `failed-upgrade OLD NEW`, `abort-install [OLD NEW]`, `abort-upgrade OLD NEW` | new script, unwinds |
| `postrm` | `disappear OVERWRITER VERSION` | every file of this package was overwritten by another package (no `prerm` runs for it) |

The empty second argument of `postinst configure` is a real argument: `$#` is 2, not 1, and `"${2-}"` and `"$2"` are both empty.
The lab asserts this against its model of the call (see the worked example).

The unpack order (Policy 6.6, confirmed against the call sites in `unpack.c`, around lines 1460 to 1680) is: old `prerm upgrade`, deconfigure packages broken by `Breaks`, `prerm remove in-favour` for each conflictor, new `preinst`, unpack files, old `postrm upgrade`, point of no return, disappear handling, status `unpacked`.
Two details that the table hides:

- When old `prerm upgrade` fails, dpkg tries the new package's `prerm failed-upgrade OLD NEW`; only if that also fails does it unwind with old `postinst abort-upgrade NEW`.
  This lets a new package repair an old package's broken `prerm` (Policy 6.6).
- A failed `preinst` unwinds with `new-postrm abort-upgrade OLD NEW` and then `old-postinst abort-upgrade NEW`, and the file unpack has not started yet (Policy 6.6).

What a script may assume about its dependencies depends on the call (Policy 6.5):

- `preinst` runs before its package is unpacked, so it cannot rely on the package's own files, and only essential packages and `Pre-Depends` may be assumed available, possibly only `Unpacked` or `Half-Configured`.
- `postinst configure` sees every dependency at least `Unpacked`, and configured unless the dependencies are circular.
- `prerm` sees the package at least `Half-Installed` and its dependencies at least `Half-Installed`, and `Unpacked` if no error occurred.
- An abort call such as `preinst abort-upgrade` may find the package's files partly new and partly missing, and its dependencies unavailable.

### 4. Configure

`dpkg --configure` (and the second half of `--install`) runs `deferred_configure` (`src/main/configure.c`).
It refuses a package that is not `unpacked` or `half-configured`, and it checks dependencies: a package whose dependencies are not yet configured is re-queued (`DEP_CHECK_DEFER`) and not failed, which is why `postinst` may assume its dependencies are configured except in circular-dependency cases (Policy 6.5).
Then, for a package in `unpacked`, dpkg updates every conffile (next section), sets `half-configured`, runs `maintscript_postinst(pkg, "configure", configversion-or-"", NULL)`, and on success sets `installed`.
Policy 6.7: "No attempt is made to unwind after errors during configuration."
A failed `postinst configure` leaves `half-configured`, and the administrator or `apt` retries it, so the second run must finish what the first started.

### 5. Remove and purge

`deferred_remove` (`src/main/remove.c`) calls `prerm remove`; the files go; `removal_bulk_remove_files` calls `postrm remove`; conffiles stay.
A package with no `postrm` and no conffiles has no difference between remove and purge and is purged by `remove` (Policy 6.8; dpkg(1) `--remove`).
`purge` removes conffiles and their backups (`~`, `#*#`, `%`, `.dpkg-old`, `.dpkg-new`, `.dpkg-tmp`) and then calls `postrm purge`; the final call is why config files that a script created itself must be deleted in `postrm purge` (dpkg(1) `--purge`: "the package's postrm script ... has to take care of their removal").
`prerm remove` failing is unwound with `postinst abort-remove`; a failing `postrm remove` has no unwind and leaves `half-installed`.

### 6. Conffiles: what dpkg decides before `postinst` runs

A conffile is a path listed in `DEBIAN/conffiles`; flag `remove-on-upgrade` (since dpkg 1.20.6) marks an obsolete one that dpkg deletes on the next upgrade, and such a file must not exist in the package (deb-conffiles(5)).
During unpack dpkg writes the new version as `PATH.dpkg-new`.
In `deferred_configure_conffile` it hashes the on-disk file (`currenthash`), the shipped file (`newdisthash`), and compares both with the hash recorded at the last install (`conff->hash`); the hash is MD5, 32 hex digits (`MD5HASHLEN` in `lib/dpkg/dpkg.h`).
The decision table `conffoptcells[useredited][distedited]` is:

| | distributor did not change it | distributor changed it |
|---|---|---|
| user did not edit | keep | install new silently |
| user edited | keep | prompt, default keep |

Special cases checked before the table: on-disk equals shipped means `identical` and no question; a missing file with `--force-confmiss` is reinstalled; a recorded hash of the literal `newconffile` means the file is new to dpkg, so it is installed if absent and otherwise prompts with default keep; `--force-confask` prompts for any user-edited file.
Only a prompt is influenced by `--force-confnew`, `--force-confold`, and `--force-confdef` (`promptconfaction` returns early when the decision carries no `CFOF_PROMPT` flag), and an answer taken at a prompt or forced in its place keeps a backup: `.dpkg-old` when the new file is installed, `.dpkg-dist` when the old file is kept (`dpkg(1)` FILES; `deferred_configure_conffile`).
`--force-confdef` takes the default action and wins over `--force-confnew` and `--force-confold` whenever a default exists.
At the prompt, end-of-file on stdin is an error: `end of file on <standard input> at conffile prompt` (`show_prompt`), which is how an unattended upgrade without a `--force-conf*` option fails.
The lab's `conffile-decision.sh` is a model of this logic, and the tests assert each cell.

Policy 10.7.3 gives two disjoint ways to handle a config file: make it a conffile (the default version is shipped and no script may touch it), or let the scripts create and maintain it (the file must not be a conffile and must be removed on purge); "these two styles of configuration file handling must not be mixed" or dpkg asks about the file at every upgrade.
Policy 10.7.4: "The maintainer scripts must not alter a conffile of any package, including the one the scripts belong to."

### 7. `dpkg-maintscript-helper`: the conffile life-cycle calls

Renaming or deleting a conffile needs cooperation across three scripts, because the old version's `prerm` and the new version's `preinst` run before the new files exist.
`dpkg-maintscript-helper` implements four commands: `rm_conffile`, `mv_conffile`, `symlink_to_dir`, `dir_to_symlink`, plus `supports COMMAND` that exits 0 when the running helper knows a command (`src/dpkg-maintscript-helper.sh`, `case "$command"`).
A package calls the same line from `preinst`, `postinst`, and `postrm`, ending in `-- "$@"`; the helper reads `DPKG_MAINTSCRIPT_NAME` to know which phase it is in, and fails if that variable or `DPKG_MAINTSCRIPT_PACKAGE` is missing.
For `rm_conffile CONF LASTVERSION`:

1. `preinst install|upgrade OLD`, when `dpkg --compare-versions OLD le-nl LASTVERSION`, runs `prepare_rm_conffile`: if the file exists and the package owns it, `mv` it to `CONF.dpkg-remove` when its MD5 equals the one recorded in the `Conffiles` field and to `CONF.dpkg-backup` otherwise; a missing file or one the package does not own is left alone (`ensure_package_owns_file ... || return 0`).
2. `postinst configure OLD` runs `finish_rm_conffile`: deletes `.dpkg-remove`, or renames `.dpkg-backup` to `.dpkg-bak` and tells the user the obsolete file "has been modified locally".
3. `postrm abort-install` and `abort-upgrade` run `abort_rm_conffile`, which moves the file back, and `postrm purge` deletes the leftovers.

Every path is prefixed with `"$DPKG_ROOT"`, which is how the same script works in a chroot-less install.
The helper is itself a `#!/bin/sh` script that uses `local` and `-o` inside `[ ... ]`, the two non-POSIX features Policy 10.4 allows.
`debhelper` can drive it from a file `debian/PACKAGE.maintscript` without the `-- "$@"` part, and with compat 10 or later may rewrite `rm_conffile` entries into the declarative `remove-on-upgrade` flag (dh_installdeb(1)).
The lab's `rm-conffile.sh` is a simplified model with integer versions.

### 8. `debhelper` and the `#DEBHELPER#` token

Most packages do not write the generated half of a maintainer script.
`dh_installdeb` copies `debian/PACKAGE.postinst` and the others into `DEBIAN/` and replaces the token `#DEBHELPER#` with the shell snippets that other `dh_*` commands wrote (debhelper(7), "Automatic generation of Debian install scripts").
If no script file exists and some snippet is needed, debhelper creates the whole script; if a script exists without the token, the generated code is dropped, which Lintian flags as `maintainer-script-lacks-debhelper-token`.
debhelper(7) advises putting `set -e`, debconf initialization, and hand-written configuration management before the token and letting the generated start and stop code run first.
The token is limited: a token may contain at most 50 substitution variables, and the expansion must not exceed 4096 characters or 3 times the input, whichever is larger (debhelper(7), "Substitution limits", as of 2026-11).

A representative snippet, reformatted from `autoscripts/postinst-systemd-restart` (debhelper master, 2026-11-28; tokens `#UNITFILES#` and `#RESTART_ACTION#` are filled by `dh_installsystemd`):

```sh
if [ "$1" = "configure" ] || [ "$1" = "abort-upgrade" ] || [ "$1" = "abort-deconfigure" ] || [ "$1" = "abort-remove" ] ; then
  if [ -d /run/systemd/system ]; then
    systemctl --system daemon-reload >/dev/null || true
    if [ -n "$2" ]; then
      _dh_action=#RESTART_ACTION#
    else
      _dh_action=start
    fi
    deb-systemd-invoke $_dh_action #UNITFILES# >/dev/null || true
  fi
fi
```

Reading it as a protocol is the point: it acts on `configure` and on three abort unwinds, so a failed upgrade restarts the old service; the empty `$2` selects `start` for a fresh install and the restart action for an upgrade; the `-d /run/systemd/system` test skips containers and chroots with no running systemd; and `|| true` after each call makes a service that fails to start unable to break the install.
The matching `prerm-systemd` snippet runs `deb-systemd-invoke stop` under the same directory test, and `postrm-systemd` masks units on `remove` and purges their state on `purge`, each guarded by `[ -x "/usr/bin/deb-systemd-helper" ]` because `postrm` may run without non-essential helpers.
`deb-systemd-helper` enables units even when systemd is not running, "in order to be able to switch from sysvinit to systemd and back" (dh_installsystemd(1)).
Other generated blocks cover `debconf` purge (`postrm-debconf`: `if [ "$1" = purge ] && [ -e /usr/share/debconf/confmodule ]; then . /usr/share/debconf/confmodule; db_purge; fi`), alternatives, and `ucf`.

### 9. `debconf`

A package that asks questions ships a `config` script and `templates`; `dpkg` does not know about them, so `postinst` sources `/usr/share/debconf/confmodule`, which starts debconf if it is not running and re-execs the script (debconf-devel(7), HACKS).
Consequences documented there: source the module on the first lines of `postinst`, "even if you won't be running any db_* commands"; do not write to stdout in `postinst`, because stdout belongs to the protocol; use `|| true` after `db_input` and `db_go`, which return nonzero when a question is skipped or the user backs up; and tell debconf to `STOP` (`db_stop`) when the script launches a daemon, because the daemon would inherit file descriptor 3 and debconf could not tell when the script ends (debconf-devel(7), THE POSTINST SCRIPT and HACKS).
`debconf` sets `DEBCONF_RECONFIGURE=1` before it runs `postinst` for a reconfigure, so a script should also accept a first argument `reconfigure` as `configure` (debconf-devel(7)).
Policy 6.3: scripts are "not guaranteed to run with a controlling terminal" and must fall back to non-interactive behavior; a script that prompts through debconf may rely on it to do so.

### 10. Services: `invoke-rc.d`, `policy-rc.d`, `deb-systemd-invoke`

Policy 9.3.3.2: "The package maintainer scripts must use `invoke-rc.d` to invoke the `/etc/init.d/*` init scripts or equivalent instead of calling them directly."
`invoke-rc.d` consults runlevels and an optional `/usr/sbin/policy-rc.d`; the policy layer exists to stop upgrades starting daemons out of runlevel and to stop packages starting daemons inside a chroot jail (invoke-rc.d(8)).
`invoke-rc.d` returns the init script's status when it ran; the codes 100 to 106 are its own, where 100 is an unknown service, 101 an action denied by policy (reported as 101 only with `--disclose-deny` or `--query`; otherwise it exits 0), 104 allowed under `--query`, and 106 a fallback requested.
A `policy-rc.d` that answers "deny" is how container builds avoid starting services in `postinst`.

### 11. Triggers

`DEBIAN/triggers` lists directives `interest`, `interest-await`, `interest-noawait`, `activate`, `activate-await`, `activate-noawait`, one per line, with `#` comments (deb-triggers(5)).
When a trigger fires, the interested package's `postinst` is called with `triggered "name1 name2"` as `$1` and `$2`.
The `-noawait` forms exist so triggering packages do not stay in `triggers-awaited`; they need dpkg 1.16.1 or newer, and the `-await` aliases need 1.17.21, and older dpkg treats unknown directives as an error that blocks installation.
Triggers replace per-package calls such as `ldconfig` in each `postinst`; see [[Cpp-System-Packaging-Deb-RPM-and-Homebrew]] for that case.
A script with `*) exit 1 ;;` for unknown actions will fail the whole install if the package declared an `interest` and forgot to handle `triggered` (derived from deb-postinst(5) and deb-triggers(5), not seen as a reported incident).

### 12. Alternatives, diversions

`update-alternatives` is "usually called from ... `postinst` (configure) to install the alternative and from `prerm` and `postrm` (remove) to remove the alternative"; calling it on `upgrade` or `disappear` "can lose the manual state of an alternative, or make the alternative temporarily flip-flop" (update-alternatives(1)).
`dpkg-divert` "can be used through the package maintainer scripts to move a file away when it causes a conflict" (dpkg-divert(1)); the diversion is dpkg state outside the file list, so a script that adds one owns removing it again.

### 13. `set -e` in this context

POSIX.1-2024 XCU 2.15, `set -e`: the shell exits when a command fails, except for a non-final stage of a pipeline, a command substitution's subshell, the condition lists of `while`, `until`, `if`, and `elif`, a `!` pipeline, and any command of an AND-OR list other than the last.
The practical results for a `postinst`:

- A function called from an `if` condition runs with `-e` off all the way down (lab test).
- `x=$(cmd)` exits on failure, but `export x=$(cmd)` does not, because the failing command is a substitution inside an argument of `export`, whose own status is 0 (lab test).
- A script whose final line is `[ -x /usr/sbin/foo ] && foo --reload` exits with status 1 when `foo` is missing, even though `-e` did not trigger, and `dpkg` reads that as a failed `postinst` (Policy 6.4; lab test).
  Ending with `exit 0`, as the toy scripts do, fixes it.
- `. /usr/share/debconf/confmodule` on a missing file is a special built-in error: a POSIX shell exits (POSIX.1-2024 XCU 2.8.1), bash outside POSIX mode and native zsh do not.
  That is why `postrm` guards the source with `[ -e ... ]` (Policy 6.5, note 4).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Maintainer scripts per package | 4 (`preinst`, `postinst`, `prerm`, `postrm`), plus `config` for debconf | Policy 4.7.4.1, 6.1 and debconf-devel(7) |
| Environment variables dpkg sets in `maintscript_exec` | 6 (`DPKG_MAINTSCRIPT_PACKAGE`, `_PACKAGE_REFCOUNT`, `_ARCH`, `_NAME`, `_DEBUG`, `DPKG_RUNNING_VERSION`), plus `DPKG_ROOT` and `DPKG_ADMINDIR` | dpkg `script.c` (git main, as of 2026-11-28); dpkg(1) |
| Script mode repair | `chmod 0755` when `(mode & 0555) != 0555` | dpkg `script.c`, `setexecute` |
| Signals ignored by the dpkg parent while a script runs | 2 (`SIGINT`, `SIGQUIT`) | dpkg `lib/dpkg/subproc.c`, `signo_ignores` |
| Conffile hash | MD5, 32 hex characters | dpkg `lib/dpkg/dpkg.h`, `MD5HASHLEN` |
| Conffile decision cells | 4 (`conffoptcells[2][2]`), 1 of which prompts | dpkg `configure.c` |
| `invoke-rc.d` own status codes | 100 to 106; 101 is "action not allowed" | invoke-rc.d(8), init-system-helpers 1.69+nmu3 |
| `remove-on-upgrade` conffile flag | since dpkg 1.20.6 | deb-conffiles(5) |
| `--force-script-chrootless` and `DPKG_ROOT` | since dpkg 1.18.5 | dpkg(1) |
| debhelper substitution limit | 50 variables per token; 4096 characters or 3 times the input | debhelper(7), as of 2026-11 |
| dpkg versions in the manual pages | unstable 1.23.12, trixie 1.22.22 | manpages.debian.org page headers, converted 2026-11-26 |
| Debian Policy version read | 4.7.4.1 | debian.org, 2026-11-28 |
| Script calls in a clean fresh install (model) | 2 (`preinst install`, `postinst configure ''`) | lab trace under dash, 2026-11-28 |
| Script calls in a clean upgrade (model) | 4 (`prerm`, `preinst`, `postrm`, `postinst`) | lab trace under dash, 2026-11-28 |
| Script calls to remove then purge (model) | 3 (`prerm remove`, `postrm remove`, `postrm purge`) | lab trace under dash, 2026-11-28 |
| Calls before a failed `preinst upgrade` is fully unwound (model) | 4 | lab trace under dash, 2026-11-28 |

## Portability

Maintainer scripts run on Debian and derivatives where `/bin/sh` is a POSIX shell (dash by default; the matrix's Debian image has dash 0.5.12), and Policy 10.4 states the contract: POSIX.1-2017 shell language plus `echo -n` that does not print a newline when it is a built-in, `test -a` and `-o`, `local` including `local a b c=delta d`, XSI `kill -SIGNAL` with the numeric signals 0, 1, 2, 3, 6, 9, 14, 15, and numeric `trap` signals including 13.
Policy suggests `checkbashisms` from `devscripts` and running under `posh` to find violations.
Anything else needs a different shebang and a dependency on the shell's package, except `bash`, which is `Essential`.

| Shell | `local` | `echo -n x` | `echo 'a\tb'` | `.` of a missing file | Notes |
|---|---|---|---|---|---|
| POSIX sh | not in POSIX; added by Policy 10.4 | added by Policy 10.4 | implementation-defined; XSI interprets the escape (POSIX.1-2024 `echo`) | non-interactive shell exits (POSIX.1-2024 XCU 2.8.1) | `set -e` exceptions as in section 13 |
| macOS `/bin/sh` (bash 3.2.57, POSIX mode) | works | prints `-n x` and a newline (measured 2026-11-28) | tab (backslash interpreted, measured) | exits, status 1 (measured) | breaks Policy 10.4 `echo -n` |
| macOS `/bin/bash` 3.2.57 | works | no newline | literal backslash-t | continues (measured) | |
| bash 5.3 | works | no newline | literal backslash-t | continues; exits after `set -o posix` (lab) | |
| zsh 5.9 native | works | no newline | tab | continues (lab) | does not split unquoted `$x` (matrix) |
| `zsh --emulate sh` | works | no newline | literal backslash-t (`BSD_ECHO` is on in sh emulation, measured 2026-11-28) | exits, status 1 (measured) | splits unquoted `$x` (matrix) |
| dash 0.5.13.5 (Homebrew) | works | no newline | tab | exits, status 2 (measured) | `$'a'` accepted here; the matrix's 0.5.12 takes `$'...'` literally |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | missing: `local: not found` (measured) | no newline | literal backslash-t | exits, status 1 (measured) | 93u+m 1.0.10 differs in other areas (matrix) |
| posh 0.14.1 | not run here | not run here | not run here | exits (lab asserts POSIX) | no `alias`; `export x=$v` field-splits; aborts on empty `"$@"` under `set -u` (matrix); under `set -e`, `true && false; echo reached` prints `reached` with status 0 (lab) |
| mksh, yash | not run here | not run here | not run here | exits (lab asserts POSIX) | yash exits 384 + N on a signal (matrix) |
| BusyBox ash 1.37.0 | not run here | not run here | not run here | exits (lab asserts POSIX) | `$'...'` partial (matrix) |

The `.` column is asserted per family by the lab's `sourcing a missing file` test; every other cell labelled "measured" was produced by one-off probes on the author's Mac on 2026-11-28 (dash 0.5.13.5, bash 5.3.20, bash 3.2.57, zsh 5.9.2, ksh93u+ 2012), and "not run here" cells are left for the matrix and are not claims.
Utility differences matter less than shell differences because the script only runs on Debian, but a lab or CI that runs it on macOS meets BSD tools: BSD `sed -i EXPR FILE` fails there (`invalid command code`, measured 2026-11-28), while GNU `sed -i` takes an optional suffix.
The portable output primitive is `printf '%s'`: it prints backslashes verbatim and adds no newline in every shell (lab test).
Native zsh is not a valid `/bin/sh` for these scripts because it does not field split unquoted parameters.
The `uutils` coreutils are not exercised by this lab, although Ubuntu 25.10, a Debian derivative, ships them as its default core utilities through the `rust-coreutils` package, with GNU coreutils kept alongside (Ubuntu 25.10 release notes, as of 2026-11).

## Worked example

The lab is [lab](../labs/18-debian-maintainer-scripts/).
`fakedpkg.sh` is a model of dpkg's call sequence for one package named `hello`; it is not dpkg, and its job is to make the order and unwind rules of Policy 6.5 to 6.8 testable.
`hello-scripts/` holds four real maintainer scripts for the toy package, run under whichever shell the matrix selects.

Simplified excerpt of `hello-scripts/postinst` (comments trimmed):

```sh
#!/bin/sh
set -e

root=${DPKG_ROOT-}
conf=$root/etc/hello.conf
state=$root/var/lib/hello

case $1 in
  configure)
    mkdir -p "$state" "$root/etc" "$root/run"
    if [ ! -e "$conf" ]; then
      printf '%s\n' 'greeting = hello' >"$conf"
    fi
    if [ -n "${2-}" ]; then
      printf 'upgraded-from %s\n' "$2" >"$state/last-configure"
    else
      printf 'fresh\n' >"$state/last-configure"
    fi
    printf '%s\n' "$#" >"$state/argc"
    printf '%s\n' 1 >"$root/run/hello.pid"
    ;;
  abort-upgrade | abort-remove | abort-deconfigure) ;;
  *)
    echo "postinst called with unknown argument '$1'" >&2
    exit 1
    ;;
esac
exit 0
```

The pieces are the Policy contract: `set -e`; the file is created only if absent, which makes the script idempotent and keeps an administrator's edit (Policy 6.2, 10.7.3); `$2` empty means first configure; every documented `$1` has an arm, the three abort calls do nothing, and an unknown action fails loudly; the explicit `exit 0` keeps an earlier `&&` list from deciding the status.

Run sequence captured under dash 0.5.13.5 on 2026-11-28 (`FAKEDPKG_SHELL=dash`, install 1.0, install 2.0, remove, purge; the files differ only by one version-specific payload file):

```text
[install p1.0 -> rc=0 status=installed]
[install p2.0 -> rc=0 status=installed]
[remove -> rc=0 status=config-files]
[purge -> rc=0 status=not-installed]

new-preinst install
postinst configure ''
old-prerm upgrade 2.0
new-preinst upgrade 1.0 2.0
old-postrm upgrade 2.0
postinst configure 1.0
prerm remove
postrm remove
postrm purge
```

Failure injection, `FAKEDPKG_FAIL="new-preinst:upgrade"` on the same upgrade (the second command failed, rc=1; status stayed `installed` at version 1.0):

```text
fakedpkg: preinst upgrade failed
old-prerm upgrade 2.0
new-preinst upgrade 1.0 2.0
new-postrm abort-upgrade 1.0 2.0
old-postinst abort-upgrade 2.0
```

Conffile decision model, `conffile-decision.sh [flags] OLD CUR NEW`, captured under dash:

```text
A A A -> identical
A A B -> install
A C A -> keep
A C B -> prompt-keep
--confnew A C B -> install+dpkg-old
--confold A C B -> keep+dpkg-dist
--confdef A C B -> keep+dpkg-dist
--confold A A B -> install
```

The bats file `maintainer-scripts.bats` has 38 tests: the call sequence and eight unwind paths, the toy scripts' idempotency and argument handling, the `set -e` rules, the conffile cells, and the `rm_conffile` phases.
The full file passed 37 tests under dash 0.5.13.5 on 2026-11-28 and the 38th (the AND-OR exit-status test) passed alone under dash, bash 5.3, and zsh.
On 2026-12-03 all 38 passed under every shell of both matrix images (Alpine BusyBox ash, five bash versions, dash, mksh, yash, zsh native and `--emulate sh`; Debian dash, bash 5.2.37, posh 0.14.1, ksh93u+m 1.0.10, mksh, BusyBox ash, zsh native and `--emulate sh`).
That run found two things the single-shell runs could not: posh 0.14.1 does not exit under `set -e` when the last command of an AND-OR list fails, so the `set -e` AND-OR test asserts that per family, and `fakedpkg.sh` passed `preinst install OLD NEW` as one split string, which native zsh delivered as the single argument `install 1.0 2.0`; it now passes the versions as separate arguments with `${1+"$@"}`.

## Pitfalls

> [!warning] Missing `set -e`, or trusting it too far
> Trigger: a `postinst` without `set -e`, or one that relies on `set -e` inside an `if` condition, a function called from a condition, or a non-final `&&` part.
> Symptom: a failed `mkdir` or `chown` is ignored, the script reaches `exit 0`, and `dpkg` marks the package `installed` with half the setup missing; Lintian reports `maintainer-script-ignores-errors`.
> Fix: put `set -e` in the body (not only on the `#!` line, per `maintainer-script-without-set-e`) and check the commands whose failure matters explicitly with `|| exit 1` or `if ! cmd; then ...; fi`.

> [!warning] The last command decides the exit status
> Trigger: the script ends with `[ -x /usr/sbin/foo ] && foo --reload`.
> Symptom: on a host without `foo` the test fails, `set -e` does not fire (non-final AND-OR part), the script exits 1, and `dpkg` leaves the package `half-configured` (Policy 6.4; the lab asserts the status 1 under every shell of both matrix images, 2026-12-03).
> Fix: end every script with `exit 0`, or write the test as `if [ -x ... ]; then ...; fi`.

> [!warning] `|| true` as a reflex
> Trigger: copying the debhelper idiom `deb-systemd-invoke ... || true` onto commands whose failure is a real error.
> Symptom: a failed `adduser` or schema migration is silent, the service then crashes at start-up, and the package looks healthy.
> Fix: mask only calls Policy or the snippet author deliberately treat as best effort (service start and reload), and log the rest to stderr before masking.

> [!warning] Not handling every action
> Trigger: `case $1 in configure) ... ;; esac` with no arm for `abort-upgrade`, `abort-remove`, `triggered`, `failed-upgrade`, or with a `*) exit 1` arm that predates a new trigger.
> Symptom: during an unwind an unexpected action makes your script fail, which turns a recoverable error into `half-installed`; or a package that declares `interest` in `DEBIAN/triggers` fails every trigger run with "called with unknown argument" (derived from deb-postinst(5), deb-triggers(5)).
> Fix: list every Policy 6.5 call for the script, make the abort arms no-ops or true inverses, keep the `*)` arm, and add `triggered` whenever `DEBIAN/triggers` has an `interest`.

> [!warning] Not idempotent
> Trigger: `postinst configure` does `useradd` or `echo ... >> /etc/x` unconditionally, then `dpkg --configure` retries it after an interruption.
> Symptom: the second run fails with "user exists" or duplicates lines, and the package is stuck `half-configured` (Policy 6.2, 6.7).
> Fix: guard every action with a test of the end state, as the toy `postinst` does with `[ ! -e "$conf" ]`; the lab runs it twice and compares the tree.

> [!warning] Mixing the two config-file styles, or editing a conffile
> Trigger: a file is listed in `conffiles` and a script also rewrites it with `sed -i`.
> Symptom: dpkg sees a "user edit" and prompts at every upgrade (Policy 10.7.3, 10.7.4: scripts "must not alter a conffile of any package").
> Fix: choose one style; to change a file the script owns, do not list it as a conffile, and delete it in `postrm purge`.

> [!warning] A `postrm` that needs a non-essential tool
> Trigger: `postrm purge` runs `db_purge` or a package-provided helper without checking it exists.
> Symptom: after the dependency was removed, `purge` fails with "not found", and the package cannot be purged (Policy 6.5: "all postrm actions must only rely on essential packages and must gracefully skip any actions that require the package's dependencies").
> Fix: guard with `[ -e FILE ]` or `command -v`, as in the Policy example for `confmodule`.

> [!warning] Starting daemons directly
> Trigger: `postinst` runs `/etc/init.d/foo start` or `systemctl start foo`.
> Symptom: the daemon starts in a chroot or a container image build, ignoring `policy-rc.d` (Policy 9.3.3.2; invoke-rc.d(8)).
> Fix: use `invoke-rc.d`, or let `dh_installsystemd` generate `deb-systemd-invoke` blocks guarded by `[ -d /run/systemd/system ]`.

> [!warning] debconf confmodule placed late, or output on stdout
> Trigger: `. /usr/share/debconf/confmodule` is not near the top of `postinst`, or the script prints with `echo` to stdout.
> Symptom: the script is re-executed from the top and runs its side effects twice, or debconf parses your text as a protocol reply (debconf-devel(7), "THE POSTINST SCRIPT" and HACKS).
> Fix: source the module first, send diagnostics to stderr, and run `db_stop` before starting a daemon.

> [!warning] Interactive prompt with no terminal
> Trigger: a script calls `read`, or an unattended upgrade hits a conffile prompt.
> Symptom: the build job hangs, or dpkg stops with `end of file on <standard input> at conffile prompt` (`configure.c`, `show_prompt`).
> Fix: scripts must fall back to non-interactive behavior (Policy 6.3); operators pass `--force-confdef --force-confold` (dpkg(1)), which the lab models as `keep+dpkg-dist`.

> [!warning] Predictable temporary files and unsafe `chown` in root scripts
> Trigger: a script writes `/tmp/foo-errors` or runs `chown`/`chmod` on a path inside a directory a lower-privileged user controls.
> Symptom: CVE-2008-5366 (ppp `postinst` symlink attack on `/tmp/probe-finished` and `/tmp/ppp-errors`, NVD 2008-12-08); CVE-2017-9525 (cron `postinst` "allows for group-crontab-to-root privilege escalation via symlink attacks against unsafe usage of the chown and chmod programs", NVD 2017-06-09); CVE-2016-9774 (tomcat6, tomcat7, tomcat8 `postinst` symlink attack on the Catalina `localhost` directory, NVD 2017-03-23).
> Fix: `mktemp` (Policy 10.4 requires an atomic create-or-fail mechanism for files in world-writable directories) and never operate as root on paths a less-privileged user can replace with a symlink; see [[Temporary-File-Attacks]].

> [!warning] Bashisms under `#!/bin/sh`
> Trigger: `[[ ... ]]`, arrays, `$'...'`, `echo -e`, or `source`.
> Symptom: works on a bash-as-sh developer machine, fails under dash: `[[` and `source` are "not found" and `echo -e x` prints `-e x` (measured under dash 0.5.13.5, 2026-11-28); `$'...'` is taken literally by dash 0.5.12 and posh 0.14.1 (matrix).
> Fix: run `checkbashisms` and a posh/dash pass as Policy 10.4 suggests, use `printf`, or declare `#!/bin/bash` and depend on bash.

> [!warning] A missing `#DEBHELPER#` token
> Trigger: a hand-written `postinst` without the token in a package that uses debhelper commands such as `dh_installsystemd`.
> Symptom: the unit is never enabled and the service is never started on install; Lintian warns `maintainer-script-lacks-debhelper-token`.
> Fix: add the token on its own line after `set -e` and any debconf initialization.

## Security and robustness

- Maintainer scripts run as root on every machine that installs the package, with the environment `dpkg` inherited plus the `DPKG_*` variables of section 2; installing a `.deb` from an untrusted source is running its `postinst` as root.
  dpkg(1) SECURITY: write operations "must never be delegated to an untrusted user or be done on untrusted packages".
  dpkg-deb(1) SECURITY: examining untrusted archives is a security boundary, and doing it as root is "strongly discouraged".
  There is no authentication on a bare `.deb` file (dpkg-deb(1) BUGS); trust comes from the archive signature that `apt` verifies.
- Inspect before installing: extract the control archive with `dpkg-deb --control PKG.deb DIR` into a scratch directory as an unprivileged user and read `DIR/postinst`.
- `--force-script-chrootless` skips the `chroot` and runs scripts against the host with `DPKG_ROOT` set; dpkg(1) warns "This can destroy your host system". Scripts that ignore `DPKG_ROOT` write to the real `/etc`.
  The helper script and the toy scripts prefix every path with `"${DPKG_ROOT-}"` to be correct in both modes.
- Symlink races are the recurring bug class in this section's CVEs: do not create or chown files in a directory that an unprivileged account can write, create files with `mktemp`, and avoid following symlinks in paths that cross a group-writable directory.
  [[Sandboxing-Scripts]] and [[PATH-Hijacking]] cover the shell side of the same threat model.
- Failure handling is part of robustness: a script killed by a signal, or a power loss, leaves the package in `half-configured` or `half-installed`, and the next `dpkg --configure` or reinstall re-runs the script, which is the case Policy 6.2 requires you to survive.
- SELinux: with libselinux, dpkg sets the context `dpkg_script_t` for the script (`maintscript_set_exec_context`).

## The principal's view

The decision is how much imperative shell a package should carry, and the answer is as little as the tooling allows.
A conffile, a `remove-on-upgrade` flag, a trigger, a systemd unit enabled by `dh_installsystemd`, or a `dpkg-maintscript-helper` line is reviewed once by the Debian toolchain and has tested unwind behavior; a hand-written `postinst` is a program that must be correct under every call shape in Policy 6.5, run as root, on machines you cannot see.
When a script is unavoidable, keep it a thin driver: every action is idempotent, every state test looks at the end state, all real logic lives in a program shipped by the package (testable on its own, with a language that has exit codes and types), and the script exits 0 explicitly.
The trade-off is that logic outside the script cannot run in `postrm` after the package's files are gone, so purge-time cleanup must stay in shell with only essential tools.
Use a different tool when the audience is not Debian: a cross-distribution bootstrap should be an installer script ([[Installer-Script-Design]]) or a native package per ecosystem ([[Cpp-System-Packaging-Deb-RPM-and-Homebrew]], [[Homebrew-Formulas]]), not a `.deb` with branching scripts; when the logic needs a real language, ship a Python or C++ helper and call it from a four-line shell shim; when the state must live in `/etc` and merge with administrators' edits, prefer a conffile plus a drop-in directory so that no script ever has to rewrite the file.
Test strategy: replay the Policy 6.5 matrix, including the abort calls, against the scripts in a container with `dpkg` and `--force-confdef`, and run them under dash and posh; the lab's model shows the shape of those tests, and the real `dpkg` run is what finally decides.

## Interview questions

> [!question] L5: What arguments does `postinst` get on a fresh install, and how does it tell fresh install from upgrade?
>
> > [!success]- Answer
> > On a fresh install `dpkg` runs `preinst install` and later `postinst configure` with an empty second argument.
> > On an upgrade the second argument of `postinst configure` is the last configured version, such as `1.0`.
> > Scripts test `[ -n "$2" ]` (or `"${2-}"`) to tell them apart; debhelper uses the same test to choose `start` or `restart`.
> >
> > Follow-up: Is `$#` 1 or 2 on a fresh install, and why does it matter under `set -u`?

> [!question] L5: Why do debhelper snippets end service calls with `|| true`?
>
> > [!success]- Answer
> > Because the script runs under `set -e` and a failing service start would otherwise fail the install.
> > A service that cannot start in a container or chroot is not a reason to leave the package half-configured.
> > The mask is deliberate for best-effort actions and is wrong for real setup failures.
> >
> > Follow-up: Which calls in a `postinst` should never be masked?

> [!question] L5: Predict the output.
>
> ```sh
> #!/bin/sh
> set -e
> f() { false; echo after; }
> if f; then echo yes; fi
> false && true
> echo end
> ```
>
> > [!success]- Answer
> > It prints `after`, `yes`, and `end`, and exits 0.
> > `set -e` is ignored in the condition list of `if`, including inside the function it calls (POSIX.1-2024 XCU 2.15, `set -e`).
> > `false && true` fails in a non-final AND-OR position, which is also ignored.
> > The lab asserts both behaviors.
> >
> > Follow-up: What changes if the script's last line is `false && true`?

> [!question] L6: Debug this script: a package's `postinst` ends with `[ -x /usr/sbin/foo ] && foo --reload`, and installs fail on machines without `foo`; why?
>
> > [!success]- Answer
> > The `[` returns 1, `set -e` ignores it because it is the non-final part of an AND-OR list, and the script's exit status is the last command's status, 1.
> > `dpkg` treats the nonzero status as a failed `postinst configure` and leaves the package `half-configured`.
> > Fix with `if [ -x /usr/sbin/foo ]; then foo --reload; fi` followed by `exit 0`.
> >
> > Follow-up: Would `foo --reload || true` be correct, and what does it hide?

> [!question] L6: Walk through what dpkg runs when the new `preinst upgrade` fails.
>
> > [!success]- Answer
> > Old `prerm upgrade NEW` has already run.
> > New `preinst upgrade OLD NEW` fails, so dpkg calls new `postrm abort-upgrade OLD NEW` and then old `postinst abort-upgrade NEW`.
> > No file of the new version was unpacked yet, and the old version ends `installed` (Policy 6.6).
> > The lab asserts the exact four calls and that the new payload file does not exist.
> >
> > Follow-up: Which script is run from the stored copy and which from the unpacked control directory?

> [!question] L6: Why does an unattended `apt` upgrade stop with a conffile prompt error, and how is it avoided?
>
> > [!success]- Answer
> > A conffile edited locally and also changed by the distributor reaches the prompt cell.
> > With no terminal, reading the answer hits end-of-file and dpkg fails with `end of file on <standard input> at conffile prompt` (`configure.c`, `show_prompt`).
> > Passing `--force-confdef` takes the default (keep), `--force-confold` keeps the old file, `--force-confnew` installs the new one, and each leaves `.dpkg-dist` or `.dpkg-old`.
> > The force options do not affect the cell where the user never edited the file; that updates silently.
> >
> > Follow-up: What happens with `--force-confold` for a file the user never edited and the distributor changed?

> [!question] L6: Why must `postrm` tolerate missing dependencies, and how do you write the guard?
>
> > [!success]- Answer
> > By the time `postrm` runs, the package may only be `unpacked` and its dependencies may be removed or deconfigured.
> > Policy 6.5 allows reliance only on essential packages and requires skipping what is unavailable.
> > The guard is a test such as `[ "$1" = purge ] && [ -e /usr/share/debconf/confmodule ]` before sourcing and calling `db_purge`.
> >
> > Follow-up: Why is the missing-file case worse for `.` than for an ordinary command in POSIX shells?

> [!question] L7: How do you design a package upgrade that renames `/etc/foo.conf` to `/etc/foo/main.conf` and keeps the admin's edits?
>
> > [!success]- Answer
> > Ship the new file as a conffile and call `dpkg-maintscript-helper mv_conffile /etc/foo.conf /etc/foo/main.conf LASTVERSION -- "$@"` in `preinst`, `postinst`, and `postrm`, or put the line in `debian/PACKAGE.maintscript` and let `dh_installdeb` insert it.
> > In `preinst` the helper moves the old file aside only when it is unmodified; in `postinst` it deletes that moved copy, or, if the old file still exists because the user edited it, renames the edited file onto the new name and saves any file already there as `.dpkg-new`; in `postrm abort-*` it puts the moved file back (`mv_conffile` family in the helper source).
> > The point is that a user's edits move with the file and no script rewrites a conffile by hand.
> >
> > Follow-up: How does a script check at install time that the running dpkg supports the command, and what else makes `supports` fail?

> [!question] L7: What do you check when a reviewer proposes replacing a 60-line `postinst` with a C++ helper?
>
> > [!success]- Answer
> > Where the helper lives when each script runs: it is not available in `preinst` before unpack or in `postrm` after its files are gone.
> > Idempotency of every action and the exit status contract (nonzero fails the install).
> > That `postinst` still sources debconf first and handles every Policy 6.5 call including aborts.
> > That purge-time cleanup stays in shell using only essential tools.
> > The wrapper is then four lines of shell, the logic is unit-tested, and the shell protocol code is kept minimal.
> >
> > Follow-up: What breaks if the helper is linked against a library from a package that is not `Pre-Depends`?

> [!question] L7+: Threat-model an unknown third-party `.deb`.
>
> > [!success]- Answer
> > Its `preinst` and `postinst` run as root with the full environment, so installing is running arbitrary code; the data archive is a second channel.
> > Mitigations: install only from signed repositories, extract the control archive with `dpkg-deb --control` as an unprivileged user and read the scripts first, install in a throwaway container or VM, and treat `--force-*` options as security-relevant.
> > Scripts also create risk by themselves: the NVD records for cron, ppp, and tomcat show root `postinst` scripts exploited by local users through symlinks in `/tmp` and group-writable directories.
> >
> > Follow-up: What does `--force-script-chrootless` change about the blast radius?

## Related

Prerequisites: [[Homebrew-Formulas]]

Next: [[Installer-Script-Design]]

See also: [[Cpp-System-Packaging-Deb-RPM-and-Homebrew]], [[Idempotent-Scripts]], [[Error-Handling-Patterns]], [[Exit-Code-Contracts]], [[Unofficial-Strict-Mode-Critique]], [[Temporary-File-Attacks]], [[Sandboxing-Scripts]]

## Further reading

- Debian Policy Manual, chapter 6, https://www.debian.org/doc/debian-policy/ch-maintainerscripts.html - the call protocol, unpack, configure, remove, and purge sequences, and every unwind.
- Debian Policy Manual, chapter 10 (10.4 Scripts, 10.7 Configuration files), https://www.debian.org/doc/debian-policy/ch-files.html - the `/bin/sh` contract and the two config-file styles.
- Debian Policy Manual, chapter 9 (9.3.3.2 Running init scripts), https://www.debian.org/doc/debian-policy/ch-opersys.html - why scripts must use `invoke-rc.d`.
- dpkg source, `src/main/script.c`, `unpack.c`, `configure.c`, `remove.c`, https://github.com/guillemj/dpkg - how scripts are really run and how conffile decisions are made.
- `dpkg-maintscript-helper` source and manual, https://manpages.debian.org/unstable/dpkg/dpkg-maintscript-helper.1.en.html - the three-script protocol for removing and moving conffiles.
- deb-postinst(5), deb-conffiles(5), deb-triggers(5), https://manpages.debian.org/unstable/dpkg-dev/deb-postinst.5.en.html - the formal list of calls, conffile flags, and trigger directives.
- debhelper(7) and `dh_installdeb(1)`, https://manpages.debian.org/unstable/debhelper/debhelper.7.en.html - the `#DEBHELPER#` token and its limits.
- debhelper autoscripts, https://github.com/Debian/debhelper/tree/master/autoscripts - the generated snippets you actually ship.
- debconf-devel(7), https://manpages.debian.org/unstable/debconf-doc/debconf-devel.7.en.html - why `confmodule` must be sourced first and what `STOP` is for.
- invoke-rc.d(8), https://manpages.debian.org/unstable/init-system-helpers/invoke-rc.d.8.en.html - the policy layer and exit codes 100 to 106.
- POSIX.1-2024 XCU 2.8.1 and 2.15 (`set`), https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - exactly when `-e` fires and which errors exit a non-interactive shell.
- NVD CVE-2008-5366, CVE-2016-9774, CVE-2017-9525, https://nvd.nist.gov/ - real exploited root maintainer scripts.
