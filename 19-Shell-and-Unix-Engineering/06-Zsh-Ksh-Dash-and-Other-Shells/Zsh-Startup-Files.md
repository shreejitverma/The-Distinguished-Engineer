---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://zsh.sourceforge.io/Doc/Release/Files.html"
  - "https://zsh.sourceforge.io/Doc/Release/Invocation.html"
  - "https://zsh.sourceforge.io/Doc/Release/Options.html"
  - "https://zsh.sourceforge.io/Doc/Release/Parameters.html"
  - "https://zsh.sourceforge.io/Doc/Release/Zsh-Modules.html"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/init.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/builtin.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/parse.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/options.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Modules/newuser.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Modules/zprof.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/configure.ac"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Functions/Newuser/zsh-newuser-install"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/main.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/main.c"
  - "https://magicant.github.io/yash/doc/invoke.html"
  - "https://sources.debian.org/data/main/z/zsh/5.9-8/debian/rules"
  - "https://raw.githubusercontent.com/apple-oss-distributions/zsh/main/zsh/Src/builtin.c"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2019-20044"
  - "https://support.apple.com/en-us/102360"
  - "https://attack.mitre.org/techniques/T1546/004/"
---

# Zsh Startup Files

> [!summary] Claim
> A zsh process decides which of ten startup files to read from exactly four facts (login, interactive, `RCS`/`GLOBAL_RCS`, `PRIVILEGED`) plus the name it was invoked as, so you can place every line of configuration deliberately instead of by folklore.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `run_init_scripts()` in `Src/init.c` runs once, after option parsing, and sources up to five global and five per-user files through `source()`, with the per-user directory taken from `ZDOTDIR` (else `HOME`) at the moment of each read.
- Rule: `.zshenv` is read by every zsh (scripts, `-c`, cron, `ssh host cmd`), `.zprofile` and `.zlogin` only by login shells, `.zshrc` only by interactive shells, and `.zlogout` only by an interactive login shell that exits without `exec`.
- Trap: anything printed, slow, or `PATH`-reordering in `.zshenv` or `/etc/zshenv` taxes every zsh process, and on macOS `/etc/zprofile` runs `path_helper` after your `.zshenv` and reorders `PATH` in login shells.
- Portability: none of this carries over - in sh or ksh emulation (invoked as `sh`, `ksh`, `bash`, or `--emulate sh`) zsh reads `/etc/profile`, `~/.profile`, and `ENV` like dash does, and POSIX specifies only `ENV` (POSIX.1-2024 XCU sh, ENVIRONMENT VARIABLES).
- When not to use it: a script that must behave identically everywhere should not depend on any startup file at all, so start it with `zsh -f` (or `env -i`), or use `#!/bin/sh` and a POSIX-only body.

## Mental model

```mermaid
flowchart TD
  A["exec zsh<br/>argv0, flags, uid"] --> B["parseargs<br/>emulation from name<br/>LOGIN, PRIVILEGED, INTERACTIVE"]
  B --> C{"emulation<br/>sh or ksh?"}
  C -- "yes" --> P1["login: /etc/profile<br/>then HOME/.profile"]
  P1 --> P2["interactive: ENV<br/>parameter-expanded"]
  C -- "no" --> Z1["/etc/zshenv<br/>always"]
  Z1 --> Z2["ZDOTDIR/.zshenv<br/>needs RCS, not PRIVILEGED"]
  Z2 --> Z3["login: /etc/zprofile<br/>then .zprofile"]
  Z3 --> Z4["interactive: /etc/zshrc<br/>then .zshrc"]
  Z4 --> Z5["login: /etc/zlogin<br/>then .zlogin"]
  P2 --> R["setupshin, init_misc<br/>run -c or script or prompt"]
  Z5 --> R
  R --> X["zexit"]
  X --> L{"interactive<br/>login, no exec?"}
  L -- "yes" --> Z6[".zlogout then<br/>/etc/zlogout"]
  L -- "no" --> E["process ends"]
  Z6 --> E
```

The shell first classifies itself in `parseargs`: the basename of `argv[0]` picks the emulation (a leading `s`, `b`, or `k` after an optional `r` means sh or ksh emulation), a leading `-` in `argv[0]` or `-l` makes it a login shell, and `getuid() != geteuid()` or the group equivalent sets `PRIVILEGED`.
Native zsh then reads `/etc/zshenv` unconditionally, then the per-user `.zshenv`, then the login, interactive, and login-again files in that fixed order, each gate being a plain boolean test on the classification, with `RCS` and `GLOBAL_RCS` checked at the moment of each read so a startup file can switch off the ones after it.
The sh and ksh branch skips all of that and imitates a POSIX shell instead.
Only after every startup file has run does `setupshin` open the script and `init_misc` execute the `-c` string, and when the shell leaves through `zexit` it consults the same classification once more to decide whether to read the logout files.

## How it works

### Classification before any file is read

`zsh_main()` in `Src/init.c` strips directories and a leading `-` from `argv[0]`, with a special case: if the name is `su` it substitutes the basename of `SHELL` so that `su -` runs the right emulation (zsh-5.9 Src/init.c, `zsh_main`).
`parseargs()` sets `PARSEARGS_LOGIN` when `**argv == '-'`, and `parseopts_setemulate()` then calls `emulate()`, sets `opts[LOGINSHELL]`, and computes `opts[PRIVILEGED] = (getuid() != geteuid() || getgid() != getegid())` (zsh-5.9 Src/init.c, `parseargs`, `parseopts_setemulate`).
`emulate()` in `Src/options.c` looks at the first character of the name, skipping one `r` (restricted): `c` gives csh, `k` gives ksh, `s` or `b` gives sh, anything else is zsh (zsh-5.9 Src/options.c, `emulate`).
That is why a symlink named `bash` to zsh behaves as `sh` emulation, and the lab proves it: a zsh invoked as `sh`, `ksh`, or `bash` with `-l -c` reads only `.profile`, while one invoked as `zsh` reads `.zshenv`, `.zprofile`, `.zlogin`.
The manual states the same rule in prose (zsh manual, Invocation 4.2 Compatibility).

`INTERACTIVE` starts at the value 2 ("default on if stdin is a tty") and collapses to 0 or 1 once the argument list is known: `-i` forces it on, a script operand or `-c` turns the default off, and with neither, `SHINSTDIN` is set (zsh-5.9 Src/init.c, `parseopts_setemulate` sets the 2, `parseopts` clears it for `-c`, `parseargs` for a script operand).
This is why `zsh -i -c :` is the test rig for `.zshrc` without a terminal.

### The two code paths in `run_init_scripts()`

The whole policy is one function (zsh-5.9 Src/init.c, `run_init_scripts`).
In native zsh mode, paraphrasing the control flow:

```c
source(GLOBAL_ZSHENV);                               /* no RCS test: cannot be disabled   */
if (isset(RCS) && unset(PRIVILEGED)) {
    if (interact) load_module("zsh/newuser");         /* first-run helper, see below       */
    sourcehome(".zshenv");
}
if (islogin) {
    if (isset(RCS) && isset(GLOBALRCS)) source(GLOBAL_ZPROFILE);
    if (isset(RCS) && unset(PRIVILEGED)) sourcehome(".zprofile");
}
if (interact) {
    if (isset(RCS) && isset(GLOBALRCS)) source(GLOBAL_ZSHRC);
    if (isset(RCS) && unset(PRIVILEGED)) sourcehome(".zshrc");
}
if (islogin) {
    if (isset(RCS) && isset(GLOBALRCS)) source(GLOBAL_ZLOGIN);
    if (isset(RCS) && unset(PRIVILEGED)) sourcehome(".zlogin");
}
```

Each `GLOBAL_Z*` is a string baked in at build time by `configure`: `--enable-etcdir=DIR` (default `/etc`) and per-file `--enable-zshenv=FILE` and friends, with `no` disabling a file (zsh-5.9 configure.ac, `etcdir`, `zshenv`, `zprofile`).
Debian builds with `--enable-etcdir=/etc/zsh`, so its globals are `/etc/zsh/zshenv`, `/etc/zsh/zprofile`, and so on (zsh 5.9-8 debian/rules, `CONFIGFLAGS`); the manual says only "may be in another directory, depending on the installation" (zsh manual, Files 5.1).
A build with a custom prefix goes further: on one macOS host with a Nix-built zsh the first `<sourcetrace>` line names a store path before `/etc/zshenv`, because the compiled-in `GLOBAL_ZSHENV` is a store file that itself sources `/etc/zshenv` (measured 2026-11-28).

Three consequences fall straight out of the code and are easy to get wrong:

- `GLOBAL_ZSHENV` is sourced with no condition at all, which is why the manual says "this cannot be overridden" and recommends guarding its body with `if [[ -o rcs ]]; then ...` so `zsh -f` skips the heavy part (zsh manual, Files 5.1).
- `PRIVILEGED` (a setuid process, or `-p`) suppresses every per-user file but not the global ones, because the global tests omit `unset(PRIVILEGED)`.
- `GLOBAL_RCS` gates only the globals `/etc/zprofile`, `/etc/zshrc`, `/etc/zlogin`, `/etc/zlogout`; unsetting it in `.zshenv` does not hide your own files, which the lab proves (`zshenv zprofile zshrc zlogin zlogout` still all read).

`sourcehome()` builds `ZDOTDIR/name`, falling back to `home` when `ZDOTDIR` is unset or when the emulation is sh or ksh (zsh-5.9 Src/init.c, `sourcehome`).
It reads `ZDOTDIR` with `getsparam_u` on every call, so the variable need not be exported and its value at each moment matters.
Assigning `ZDOTDIR=$HOME/zd` inside `.zshenv` redirects `.zprofile`, `.zshrc`, `.zlogin`, and `.zlogout`; assigning it inside `.zshrc` redirects only `.zlogin` and `.zlogout` (measured: `zshenv zprofile zshrc zd-zlogin zd-zlogout`).

### The sh and ksh path

When `EMULATION(EMULATE_KSH|EMULATE_SH)` holds, `run_init_scripts` reads `/etc/profile` for a login shell; then, if not `PRIVILEGED`, `HOME/.profile` for a login shell; then, if interactive, the value of `ENV` after `parsestr` and `singsub` (parameter expansion, command substitution, arithmetic) as a file name (zsh-5.9 Src/init.c, `run_init_scripts`).
A privileged process reads `/etc/suid_profile` instead.
The manual documents the same sequence but says only that `ENV` is sourced "if the ENV environment variable is set on invocation", omitting the interactive condition the code imposes (zsh manual, Invocation 4.2); the lab shows a non-interactive `zsh --emulate sh -l -c :` reads `.profile` and not `ENV`.
POSIX defines only the `ENV` half: when and only when the shell is interactive, `ENV` is subjected to parameter expansion (POSIX.1-2024 XCU 2.6.2) and used as the path of a file to execute, it is ignored when real and effective user or group IDs differ, and the file need not be processed if another user can write to it (POSIX.1-2024 XCU sh, ENVIRONMENT VARIABLES).
The `sh` page never mentions `/etc/profile` or `.profile`; those are conventions, not requirements.
The lab shows `ENV='$HOME/envfile'` is read after parameter expansion in zsh in sh mode, dash, ksh93, and bash invoked as `sh`, while a `~` in `ENV` is not expanded by zsh in sh mode or dash.

### `source()`, `.zwc` files, and the trace option

Every startup file goes through `source()`, which first calls `try_source_file()` and falls back to the text file (zsh-5.9 Src/init.c, `source`; Src/parse.c, `try_source_file`).
`try_source_file()` stats `name.zwc` and `name`, and uses the compiled file when `!rc && (rn || stc.st_mtime >= stn.st_mtime)`, that is, when the `.zwc` exists and either the original is missing or the `.zwc` is not older, in whole seconds (zsh-5.9 Src/parse.c, `try_source_file`).
If the dump header fails validation (for example, wrong zsh version), `check_dump_file` returns NULL and the text file is read.
Both edge cases are proved by the lab: with the source's mtime forced older than the `.zwc`, the stale compiled content runs; with equal mtimes the compiled file still wins; and with the source deleted, the lone `.zwc` is sourced.

`setopt SOURCE_TRACE` makes `source()` print `<sourcetrace>` through the xtrace prompt, `PS4`, before each file (zsh-5.9 Src/init.c, `source`).
In native zsh the default `PS4` is `+%N:%i> `, so each line names the file and line: `+/home/u/.zshenv:1> <sourcetrace>`.
In sh and ksh emulation the default `PS4` is `+ ` (zsh-5.9 Src/init.c, `setupvals`), so the trace says `+ <sourcetrace>` and does not name the file; the lab asserts both forms.
To trace a startup you cannot edit, use `zsh -o sourcetrace -l -i -c :`, or `zsh -x -l -i -c :` for every command.
No other shell has the option: bash, dash, ksh93, mksh, yash, and posh refuse it with a nonzero status, and BusyBox ash 1.37 prints `illegal option -o sourcetrace` and skips the command but exits 0, so a wrapper cannot detect the refusal by status there (the lab asserts each).

### Logout, `exec`, and the interactive condition

The manual says `.zlogout` and then `/etc/zlogout` are read "when a login shell exits" (zsh manual, Files 5.1), but the code is narrower.
`zexit()` reads them inside `if (isset(RCS) && interact)`, then `if (islogin && !subsh)`, and there it calls `sourcehome(".zlogout")` followed by `GLOBAL_ZLOGOUT` guarded by `RCS` and `GLOBAL_RCS` (zsh-5.9 Src/builtin.c, `zexit`).
So a non-interactive login shell (`zsh -l -c cmd`) never reads `.zlogout` although it reads `.zlogin`, and `exec`ing another program replaces the process before `zexit` runs, so no logout file is read; both are proven by the lab.
The same block also writes the history file, so `unsetopt rcs` anywhere in the session also means no history is saved (zsh manual, Files 5.1).
The `zexit` path has no `PRIVILEGED` test, so upstream zsh reads `.zlogout` for `zsh -p`, and also for sh emulation, where `sourcehome` falls back to `HOME`; the lab measured `zlogout` alone after `-p -l -i -c :` on upstream builds.
Apple's `/bin/zsh` 5.9 (arm64-apple-darwin26.0) read no `.zlogout` in the same run, an Apple divergence from the source above (as of 2026-11).
The divergence is tied to `PRIVILEGED` itself: in a `zsh -f -l -i -c 'setopt rcs; setopt privileged'` shell, Apple's build reads no `.zlogout` while zsh 5.9.2 does, and both read it after `setopt rcs` alone (measured on the macOS host, 2026-11-28); the cause is an Apple patch in `zexit`, where `sourcehome(".zlogout")` sits inside `#ifdef __APPLE__` and runs only `if (unset(PRIVILEGED))` (apple-oss-distributions/zsh, `zsh/Src/builtin.c`, `zexit`, main branch as of 2026-11).

### First-run helper and profiling

On an interactive, non-privileged, `RCS`-enabled start, `run_init_scripts` loads the `zsh/newuser` module before `.zshenv`; if native zsh finds none of `.zshenv`, `.zprofile`, `.zshrc`, `.zlogin` in `ZDOTDIR` (else `HOME`), it sources a `newuser` script from the installed script directories, which is what shows the "This is the Z Shell configuration function for new users" prompt (zsh-5.9 Src/Modules/newuser.c, `boot_`; Functions/Newuser/zsh-newuser-install).
Creating any one of those four files, even empty, silences it.

To find what makes startup slow, `zmodload zsh/zprof` at the top of `.zshenv` or `.zshrc` and `zprof` at the end; profiling covers shell functions only, not external commands, and cannot be turned off short of unloading the module (zsh manual, zsh/zprof).
For total wall time and external commands, use `zsh -x` with `PS4` carrying `%D{%s.%N}` timestamps, or time a loop of `zsh -i -c exit`.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Startup files read by native zsh | 5 per-user (`.zshenv`, `.zprofile`, `.zshrc`, `.zlogin`, `.zlogout`) and 5 global | zsh manual, Files 5.2 |
| Files read by an interactive login native zsh | up to 10: eight at startup in the order `/etc/zshenv`, `.zshenv`, `/etc/zprofile`, `.zprofile`, `/etc/zshrc`, `.zshrc`, `/etc/zlogin`, `.zlogin`, then `.zlogout` and `/etc/zlogout` at exit | zsh-5.9 Src/init.c, `run_init_scripts`; Src/builtin.c, `zexit` |
| Files read by a non-interactive, non-login `zsh -c` | 1 user file (`.zshenv`) plus `/etc/zshenv` | lab: non-interactive test |
| `.zwc` freshness test | `st_mtime` of `.zwc` `>=` source, seconds granularity | zsh-5.9 Src/parse.c, `try_source_file` |
| Built-in `PS4` | `+%N:%i> ` native, `+ ` in sh and ksh emulation | zsh-5.9 Src/init.c, `setupvals` |
| `zsh -f -i -c exit`, 20-run mean, Apple `/bin/zsh` 5.9 (arm64-apple-darwin26.0) | 7.3 ms | measured once here, 2026-11-28, not asserted by the lab |
| `zsh -d -i -c exit` with a `.zshrc` of only `autoload -Uz compinit && compinit`, five 20-run batches | 43.0 to 72.8 ms | measured once here, 2026-11-28; noisy, and some batches had a cached `.zcompdump` |
| Stock macOS `/etc/zshrc` history settings | `HISTSIZE=2000`, `SAVEHIST=1000` | stock Apple file read on the macOS host, 2026-11 |
| `zprof` summary rows | one row per function called at least once; two calls of `startup_work` print `1)    2` | zsh manual, zsh/zprof; lab: zprof test |
| Latest zsh release documented | 5.9.2, 2026-07-12 | zsh manual footer (as of 2026-11) |

The lab asserts orderings and set membership, never timings.
The four timing figures are one-off measurements to size the problem: a bare interactive start costs single-digit milliseconds, and a `compinit` in `.zshrc` costs tens of milliseconds, which is an order of magnitude on every new terminal tab.

## Portability

Each cell is either measured by the lab on the macOS host (zsh 5.9 and 5.9.2, bash 5.3 and 3.2.57, dash, ksh93u+ 2012-08-01, `sh` as bash 3.2), or read from the cited source; "matrix" marks a cell measured with the same fixture in the shell matrix images (Debian 13: zsh 5.9-8, dash 0.5.12, ksh93u+m 1.0.10, mksh R59 2025/04/26, posh 0.14.1; Alpine: BusyBox ash 1.37.0, yash 2.58.1, mksh R59 2020/10/31), 2026-11-28.
The lab fixture sets `ENV` and `BASH_ENV` in the environment and gives `HOME` one marker file per startup file.

| Shell | `-c` (non-interactive) | `-i -c` (interactive) | `-l -c` (login) | `-l -i -c` (both) |
|---|---|---|---|---|
| POSIX sh | nothing specified | `ENV` file (POSIX.1-2024 XCU sh) | no login file specified | `ENV` file only |
| zsh native | `.zshenv` | `.zshenv`, `.zshrc` | `.zshenv`, `.zprofile`, `.zlogin` | all five in order, `.zlogout` last (lab; same on Debian and Alpine, matrix) |
| zsh `--emulate sh` | nothing | `ENV` | `.profile` | `.profile`, `ENV`, then `.zlogout` (lab) |
| macOS bash 3.2, current bash 5.3 | `BASH_ENV` | `.bashrc` | `.bash_profile`, `BASH_ENV` | `.bash_profile` only (lab) |
| bash invoked as `sh` (3.2 and 5.3) | nothing | `ENV` | `.profile` | `.profile`, `ENV` (lab) |
| dash | nothing | `ENV` | `/etc/profile`, `HOME/.profile` | `.profile`, `ENV` (dash `main.c`; lab) |
| ksh93 (2012-08-01) | nothing | `ENV` | `.profile` | `.profile`, `ENV` (lab); ksh93u+m 1.0.10 reads the same (matrix) |
| mksh | nothing | `${ENV:-~/.mkshrc}` | `/etc/profile`, `HOME/.profile` | both (mksh `main.c`; matrix: `.profile` then `ENV`, and `.mkshrc` when `ENV` is unset) |
| yash | nothing | `~/.yashrc`, or `ENV` in POSIX mode | `~/.yash_profile`, not in POSIX mode | `.yash_profile` then `.yashrc`; yash never reads `/etc/profile` or `~/.profile` (yash manual, Initialization of yash; matrix: `yash -o posix -l -i -c :` read only `ENV`) |
| posh 0.14.1 | nothing | nothing, `ENV` not read under `-c` | `.profile` | `.profile` only (matrix; the lab asserts each of these exactly) |
| BusyBox ash | nothing | `ENV` | `/etc/profile`, `HOME/.profile` | both (BusyBox `ash.c`; matrix: `.profile` then `ENV`) |

One yash caveat comes from packaging, not from the shell: an interactive yash with no `~/.yashrc` loads `initialization/default` from its load path, which loads `initialization/sample`.
Upstream's sample reads neither `/etc/yashrc` nor `~/.profile`, but Alpine's yash 2.58.1 package adds `/etc/yashrc` and `~/.profile` to it, so there `yash -i -c :` and `yash -l -i -c :` read `.profile` and print a welcome banner (matrix); the lab reads the installed sample to decide which result to expect.

Utilities the lab touches: `touch -t CCYYMMDDhhmm` to pin file mtimes and `env` for the `exec` test; both exist in macOS, GNU, and BusyBox forms, and the matrix confirms them off the macOS host.
The only distro-specific path fact is where the global files live: `/etc` by default, `/etc/zsh` on Debian (zsh 5.9-8 debian/rules).

macOS adds three non-upstream files that matter here, read from the stock Apple files on the macOS host: `/etc/zprofile` sets `LANG=C.UTF-8` when unset and evaluates `/usr/libexec/path_helper -s`, `/etc/zshrc` sets `HISTSIZE`, `SAVEHIST`, bindings, and `PS1`, and disables the `log` builtin so it does not shadow `/usr/bin/log`, and it ends by sourcing `/etc/zshrc_$TERM_PROGRAM` if readable, which on Terminal.app is `/etc/zshrc_Apple_Terminal`.
Apple documents that macOS 10.15 and later use zsh as the default login and interactive shell (Apple Support, "Use zsh as the default shell on Mac").

## Worked example

The lab at [lab](../labs/06-zsh-startup-files/) builds a throwaway home directory in which every startup file appends its own name to a log, then starts the shell under test with each combination of `-c`, `-i`, `-l`, `-f`, `-p`, and `ZDOTDIR`, and asserts the exact ordered list per shell family.
The fixture, verbatim from `fixture.sh`:

```sh
#!/bin/sh
# fixture.sh DIR: build a home directory in which every startup file appends its own name to "$LOG".
# Each marker file is one portable line, so any shell that reads it records the read.
# Layout: the five zsh files, .profile, .bash_profile, .bashrc, envfile (for ENV), bashenvfile
# (for BASH_ENV), and zd/ holding the five zsh files again under a "zd-" prefix (for ZDOTDIR).
set -eu
dir=$1
mkdir -p "$dir/zd"

# marker FILE NAME: write a file whose only command appends NAME to the file named by $LOG.
marker() {
  # shellcheck disable=SC2016 # $LOG must reach the marker file unexpanded
  printf 'printf "%%s\\n" %s >>"$LOG"\n' "$2" >"$1"
}

for name in zshenv zprofile zshrc zlogin zlogout; do
  marker "$dir/.$name" "$name"
  marker "$dir/zd/.$name" "zd-$name"
done
marker "$dir/.profile" profile
marker "$dir/.bash_profile" bash_profile
marker "$dir/.bashrc" bashrc
marker "$dir/envfile" envfile
marker "$dir/bashenvfile" bashenv
```

A simplified excerpt of `startup.bats` (the `trace` helper and one test; the real file branches on `lab_shell_family` for every shell family and has a `*) false` default):

```bash
trace() {
  : >"$LOG"
  run_lab "$@"
  got=$(tr '\n' ' ' <"$LOG")
  got=${got% }
}

@test "login and interactive: the full zsh order, with .zlogout last" {
  trace -l -i -c :
  case $family in
    zsh) [ "$got" = "zshenv zprofile zshrc zlogin zlogout" ] ;;
    zsh-sh) [ "$got" = "profile envfile zlogout" ] ;;
    bash) [ "$got" = bash_profile ] ;;
    # ... dash, busybox, mksh, ksh93, yash, posh arms
    *) false ;;
  esac
}
```

Output from `LAB_SHELL=zsh bats startup.bats` on the macOS host (zsh 5.9.2), captured 2026-11-28:

```text
1..20
ok 1 non-interactive: only .zshenv in zsh, BASH_ENV in bash, nothing in the sh-family shells
ok 2 interactive: .zshenv then .zshrc in zsh, ENV in the sh family, .bashrc in bash
ok 3 login but not interactive: .zprofile and .zlogin, but no .zshrc and no .zlogout
ok 4 login and interactive: the full zsh order, with .zlogout last
ok 5 -f means NO_RCS in zsh and noglob everywhere else, zsh in sh mode included
ok 6 -f skips every user startup file in native zsh
ok 7 -p (PRIVILEGED) skips the user startup files, and upstream zsh still reads .zlogout
ok 8 ZDOTDIR moves the five zsh files, and sh mode ignores it
ok 9 ZDOTDIR assigned in .zshenv redirects every later file, even unexported
ok 10 unsetopt rcs in .zshenv stops every later file, .zlogout included
ok 11 unsetopt rcs in .zprofile stops .zshrc, .zlogin, and .zlogout
ok 12 unsetopt globalrcs does not hide the user's own files
ok 13 exec replaces the shell, so .zlogout is never read
ok 14 ENV is parameter-expanded, not tilde-expanded, before it is read
ok 15 a leading dash in argv[0] makes zsh a login shell, and only zsh honors ARGV0
ok 16 zsh invoked as sh, ksh, or bash reads .profile, invoked as zsh reads the zsh files
ok 17 a compiled .zwc is used when it is not older than the source, and alone if the source is gone
ok 18 -o sourcetrace names each startup file as it is read, in zsh only
ok 19 zsh/zprof reports a function that ran during startup, in zsh only
ok 20 ZDOTDIR assigned in .zshrc moves .zlogin and .zlogout but not the file that set it
```

The same file also passed 20 of 20 on the macOS host under Apple's `/bin/zsh`, `zsh --emulate sh`, bash 5.3, `/bin/bash` 3.2.57, `/bin/sh`, `/bin/ksh`, and dash; the Alpine and Debian matrix runs are the integrator's.
The orderings the tests assert, as a table you can reproduce by hand with `HOME` pointing at the fixture:

| Invocation | Native zsh reads |
|---|---|
| `zsh -c :` | `.zshenv` |
| `zsh -i -c :` | `.zshenv`, `.zshrc` |
| `zsh -l -c :` | `.zshenv`, `.zprofile`, `.zlogin` |
| `zsh -l -i -c :` | `.zshenv`, `.zprofile`, `.zshrc`, `.zlogin`, `.zlogout` |
| `zsh -l -i -c 'exec env true'` | same without `.zlogout` |
| `zsh -f -l -i -c :` | nothing |
| `zsh -l -i -c :` with `unsetopt rcs` in `.zprofile` | `.zshenv`, `.zprofile` |

## Pitfalls

> [!warning] Output or slow work in `.zshenv`
> Trigger: `.zshenv` (or `/etc/zshenv`) prints a banner, runs `compinit`, or calls `brew shellenv`.
> Symptom: every `zsh -c`, every `#!/usr/bin/env zsh` script, and every `ssh host command` pays for it, and a stray `echo` can corrupt protocols that read the remote shell's stdout (not measured here); sshd runs a non-interactive command "via the user's shell using its `-c` option" (sshd(8) on macOS), and `-c` still reads `.zshenv`.
> Fix: keep `.zshenv` to a few exported variables and guard anything else with `if [ -o interactive ]`; put prompts, `compinit`, and aliases in `.zshrc`.

> [!warning] `PATH` set in the wrong file
> Trigger: `export PATH=...` goes in `.zprofile`, but the terminal opens non-login interactive shells (typical for Linux terminals), or `export PATH=...` goes in `.zshrc` and a non-interactive script needs it.
> Symptom: the tool resolves in one terminal and not in cron, an IDE terminal, or a script; the PATH differs between `zsh -l`, `zsh -i`, and `zsh -c`.
> Fix: put the stable `PATH` in `.zshenv` (read by all), keep per-session additions in `.zshrc`, and verify with the lab's four invocations (`-c`, `-i`, `-l`, `-l -i`) that print the order.

> [!warning] `path_helper` reorders `PATH` on macOS login shells
> Trigger: `PATH` is built in `.zshenv`, then a login shell reads `/etc/zprofile`, which on stock macOS evaluates `/usr/libexec/path_helper -s`.
> Symptom: your first `PATH` entries move behind the system ones; measured here, `PATH=/foo:/usr/bin /usr/libexec/path_helper -s` prints a `PATH` that begins with the `/etc/paths` and `/etc/paths.d` entries and ends with `/foo`, with the duplicate `/usr/bin` dropped (2026-11-28).
> Fix: set or re-prepend `PATH` in `.zprofile` (which runs after `/etc/zprofile`), or use `typeset -U path` and reorder in `.zprofile`; the man page says `path_helper` "should not be invoked directly".

> [!warning] Stale or orphaned `.zwc`
> Trigger: `zcompile ~/.zshrc` once, then edit `~/.zshrc` within the same second, restore an older mtime from a backup, or delete `.zshrc` and leave `.zshrc.zwc`.
> Symptom: the shell runs old code that the text file no longer contains, or runs a deleted file's code; `try_source_file` prefers a `.zwc` whose mtime is `>=` the source's, and uses a lone `.zwc` when the source is gone (zsh-5.9 Src/parse.c, `try_source_file`).
> Fix: delete the `.zwc` when you delete the source, recompile after every edit in a hook or `Makefile`, and compare with `zsh -o sourcetrace -i -c :`.

> [!warning] `ZDOTDIR` set too late
> Trigger: `ZDOTDIR` assigned in `.zshrc` or `.zprofile` to relocate dotfiles.
> Symptom: the file that assigns it was already chosen, and only the later files move: assigned in `.zshrc`, `.zlogin` and `.zlogout` come from the new directory while `.zshrc` came from `HOME` (lab test 20).
> Fix: set it in `/etc/zshenv` (system-wide) or in the environment before the shell starts; in `~/.zshenv` it moves everything after `.zshenv` itself.

> [!warning] `-f` does not mean the same thing elsewhere
> Trigger: copying `zsh -f` habits into bash, dash, or zsh in sh mode.
> Symptom: in zsh `-f` is `NO_RCS` (skip every user file and the other globals, but `/etc/zshenv` is still read); in dash, bash, mksh, ksh93, yash, posh and zsh in sh mode it is `noglob`, so `echo *.txt` prints `*.txt` (lab test 5; also measured for posh, mksh, ksh93u+m, yash, and BusyBox ash in the shell matrix images).
> Fix: use `-f` only after confirming the shell, or `env -i zsh -f` plus `unsetopt` of the options you need, and note that `bash --noprofile --norc` is the bash spelling.

> [!warning] Symlinking zsh to `bash` or `sh`
> Trigger: `ln -s /bin/zsh /usr/local/bin/bash` in a container to "make bash scripts work".
> Symptom: the name's first letter selects sh emulation, so `.zshrc` and `.bashrc` are both ignored for login shells and `.profile` is read instead (lab test 16); zsh also never reads `BASH_ENV`.
> Fix: do not rely on the invocation name; call `zsh --emulate sh` explicitly if you want that mode, and see [[Zsh-Emulation-Modes]].

> [!warning] Expecting `.zlogout` to run
> Trigger: cleanup in `.zlogout` for a shell started as `zsh -l -c cmd`, or a shell that ends by `exec`.
> Symptom: the cleanup never runs because `zexit` reads the logout files only for an interactive login shell, and an `exec` skips `zexit` entirely (zsh-5.9 Src/builtin.c, `zexit`; lab tests 3 and 13).
> Fix: use `trap ... EXIT` or the `zshexit` hook function for per-process cleanup; keep `.zlogout` for interactive sessions only.

## Security and robustness

Every startup file is arbitrary code run with your identity at the start of each qualifying shell, which makes the dotfiles a persistence point: MITRE catalogs rewriting `.zshrc` and the other shell configuration files as technique T1546.004 and cites malware that appends a line to `.zshrc` to source a payload file (MITRE ATT&CK T1546.004).
Treat `~/.zshenv`, `~/.zprofile`, `~/.zshrc`, `~/.zlogin`, and `ZDOTDIR` as sensitive as `~/.ssh/authorized_keys`: owner-only write, no group or world write, and a check of the parent directory too.
`.zshenv` is the highest-value target because it runs for scripts and non-interactive remote commands, not just terminals.

The privilege model has two layers and both have gaps.
`PRIVILEGED` suppresses all per-user files when the effective IDs differ from the real ones, which is why a setuid zsh does not read an attacker's `.zshenv`; the global files still run (zsh-5.9 Src/init.c, `run_init_scripts`).
Clearing `PRIVILEGED` was itself unsafe before zsh 5.8: CVE-2019-20044 (published 2020-02-24) records that, in zsh before 5.8, attackers able to execute commands could regain privileges dropped by `--no-PRIVILEGED` because the saved uid was not overwritten, so a module run through `MODULE_PATH=... zmodload` could call `setuid()` (NVD, CVE-2019-20044).
Mitigations in practice: do not rely on `unsetopt privileged` to drop privileges, use a real privilege-drop step, and keep zsh at 5.8 or later.

Environment-controlled startup is a related hazard.
Any boundary that lets an untrusted party set `ZDOTDIR`, `ENV`, or `BASH_ENV` for a shell that starts with your uid (a wrapper that passes the environment through, a CGI or `sudo` configuration that preserves variables) chooses which file executes.
POSIX acknowledges this for `ENV`: it must be ignored when real and effective IDs differ, and the file "need not be processed" if another user can write it (POSIX.1-2024 XCU sh, ENVIRONMENT VARIABLES).
Note that dash and BusyBox ash compile the `ENV` ignore rule only for non-Linux builds (`#ifndef linux` in `dash main.c` and `ash.c`), so on Linux the check is the caller's job.

Robustness rules that follow from the mechanism:

- Make each file idempotent, because nested shells re-read `.zshrc` and a login shell started from a terminal that already exported `PATH` re-runs `.zprofile`; `typeset -U path` and sentinel variables prevent growth and double work.
- Never `exit` or `return` non-zero from a startup file expecting to abort startup; `noerrexit` is set while they run (zsh-5.9 Src/init.c, `run_init_scripts`), and an error in one file does not stop the next.
- Redirect all diagnostic output from `.zshenv` to stderr or nowhere; a startup file that writes to stdout breaks `$(zsh -c ...)` consumers.
- Test startup with `zsh -x -i -c exit 2>&1 | head` and in a clean environment with `env -i HOME=$(mktemp -d) zsh -l -i -c exit` so you know it is not leaning on the parent shell's variables.

## The principal's view

The decision is how much of your environment to put in a startup file at all, and where each piece belongs.
Treat the five files as five contracts: `.zshenv` is the environment contract for every zsh, so it must be tiny, fast, side-effect-free, and safe for scripts; `.zprofile` is the session contract (login-only environment, `PATH` additions, `ssh-agent`); `.zshrc` is the interactive contract (prompt, completion, keys, history); `.zlogin` and `.zlogout` are rarely needed.
The cost is real and per terminal: a `compinit` at 40 to 70 ms is the difference between a prompt that appears instantly and one you notice, and it is paid on every new tab, so compile with `zcompile` or cache the dump and measure with `zprof`.
The downside of `.zwc` caching is the stale-file failure above, so automate recompilation.

Prefer a plugin manager or a framework only if you can still say which file each line lands in; a startup that nobody can trace with `zsh -o sourcetrace` is a startup nobody can debug.
For configuration that must be reproducible across machines, keep the dotfiles in version control and relocate them with `ZDOTDIR` in `/etc/zshenv` or in the user's login environment, accepting that tools that hard-code `~/.zshrc` will miss the relocation.

Choose a different tool when portability matters: a CI or container entrypoint should be `#!/bin/sh` with no dependency on any startup file (see [[Dash-and-Bashisms]] and [[Choosing-a-Shell]]), because under `/bin/sh` the only specified startup behavior is `ENV` for interactive shells.
For a script that genuinely needs zsh, start it as `zsh -f` (which skips the user files but not `/etc/zshenv`) and begin with `emulate -R zsh` to reset options a global file may have changed.
When the shell landscape is the question rather than one shell's files, read [[Shell-Landscape-What-Runs-Where]].

## Interview questions

> [!question] L5: In what order does an interactive login zsh read its startup files, and which are skipped for a script?
>
> > [!success]- Answer
> > The order is `/etc/zshenv`, `.zshenv`, `/etc/zprofile`, `.zprofile`, `/etc/zshrc`, `.zshrc`, `/etc/zlogin`, `.zlogin`, and then `.zlogout` and `/etc/zlogout` at exit.
> > A script (non-interactive, non-login) reads only `/etc/zshenv` and `.zshenv`.
> > `.zshrc` needs `interactive`; `.zprofile` and `.zlogin` need `login`.
> >
> > Follow-up: Which of these is read for `zsh -c 'cmd'` started by `ssh host cmd`?

> [!question] L5: Where would you put `export PATH=...`, an alias, and a call to `compinit`, and why?
>
> > [!success]- Answer
> > The `PATH` export goes in `.zshenv` if scripts and non-interactive commands need it, otherwise `.zprofile`.
> > The alias and `compinit` go in `.zshrc`, because only interactive shells read it and they are the only ones that use them.
> > Putting `compinit` in `.zshenv` makes every script pay tens of milliseconds.
> >
> > Follow-up: What breaks if `PATH` lives only in `.zprofile` and the terminal opens non-login shells?

> [!question] L6: Predict the output when `HOME` holds one marker file per zsh startup file, each printing its own name: what do `zsh -l -c :` and `zsh -l -i -c 'exec env true'` print?
>
> > [!success]- Answer
> > The first prints `zshenv`, `zprofile`, `zlogin` in that order, because it is a login shell but not interactive, so `.zshrc` is skipped and `.zlogout` is not read.
> > The second prints `zshenv`, `zprofile`, `zshrc`, `zlogin` and no `zlogout`, because `exec` replaces the process before `zexit` can read the logout files.
> > Both outcomes are asserted by the lab.
> >
> > Follow-up: What changes if you start the same two commands as `zsh --emulate sh`?

> [!question] L6: Debug this: a user moved dotfiles with `ZDOTDIR=$HOME/.config/zsh` in `~/.zshrc`, but `.zshrc` still loads from `~`. Why, and how do you fix it?
>
> > [!success]- Answer
> > `sourcehome()` reads `ZDOTDIR` at the instant of each file read, so assigning it in `.zshrc` is too late for `.zshrc` itself and only moves `.zlogin` and `.zlogout`.
> > Set it in `/etc/zshenv` (affecting all users) or in the login environment, or in `~/.zshenv` to move every file after `.zshenv`.
> > Verify with `zsh -o sourcetrace -i -c :`.
> >
> > Follow-up: Does `ZDOTDIR` need to be exported for this to work?

> [!question] L6: Why does `PATH` look reordered in a macOS login shell even though your `.zshenv` set it carefully?
>
> > [!success]- Answer
> > A login shell reads `/etc/zprofile` after `.zshenv`, and stock macOS evaluates `path_helper -s` there, which rebuilds `PATH` from `/etc/paths` and `/etc/paths.d` and appends your leftover entries last.
> > Fix it by (re)setting `PATH` in `.zprofile`, which runs after `/etc/zprofile`.
> > Interactive non-login shells skip `/etc/zprofile`, so the symptom depends on how the terminal starts the shell.
> >
> > Follow-up: Why is `path_helper` only run for login shells?

> [!question] L7: A `.zwc` file makes an edited `.zshrc` look ignored, so what is the exact freshness rule and how does it fail?
>
> > [!success]- Answer
> > `try_source_file` uses `file.zwc` when it exists and either the source is missing or `st_mtime(.zwc) >= st_mtime(source)`, compared in whole seconds.
> > It fails when the edit lands in the same second as `zcompile`, when mtimes are restored from a backup so the source looks older, and when the source is deleted but its `.zwc` survives.
> > The remedy is to recompile on every change and remove the `.zwc` with the source.
> >
> > Follow-up: What happens if the `.zwc` was built by a different zsh version?

> [!question] L7: Explain what changes when zsh is invoked as `sh`, which files it reads, and how that differs from `zsh --emulate sh`.
>
> > [!success]- Answer
> > `emulate()` keys off the first letter of the invocation name (`s` or `b` means sh, `k` means ksh, optionally preceded by `r`), and `zsh --emulate sh` sets the same emulation explicitly.
> > In either case `run_init_scripts` takes the sh branch: `/etc/profile` and `HOME/.profile` for a login shell, then `ENV` (parameter-expanded) for an interactive one, and `ZDOTDIR` is ignored.
> > The lab shows `.zlogout` is still read at exit, because `zexit` has no emulation test.
> >
> > Follow-up: Why does the `--emulate` option have to precede all other options?

> [!question] L7: Why does `zsh -p` skip your `.zshenv`, and why is that not a complete defense?
>
> > [!success]- Answer
> > `PRIVILEGED` is set when real and effective IDs differ or by `-p`, and every per-user source call is guarded by `unset(PRIVILEGED)`, so attacker-writable user files are not read by a setuid zsh.
> > The global files are not guarded, and `zexit` reads `.zlogout` for upstream builds even in privileged mode.
> > CVE-2019-20044 shows `unsetopt privileged` did not fully drop privileges before zsh 5.8.
> >
> > Follow-up: What is the right way to drop privileges instead?

> [!question] L7: Design the startup layout for a team that needs a reproducible, auditable zsh environment on macOS and Debian.
>
> > [!success]- Answer
> > Put a minimal, side-effect-free `.zshenv` (a few exports, `PATH`) under version control and keep every interactive concern in `.zshrc`.
> > Relocate with `ZDOTDIR` set in `/etc/zshenv`, remember Debian's globals are in `/etc/zsh` and macOS adds `path_helper` in `/etc/zprofile`, and reset `PATH` in `.zprofile`.
> > Add a CI check that starts `env -i HOME=<tmp> zsh -l -i -c exit` and compares the `zsh -o sourcetrace` file list against an expected list.
> >
> > Follow-up: How would you detect a stale `.zwc` in CI?

## Related

Prerequisites: [[Zsh-Completion-System]]

Next: [[Zsh-Emulation-Modes]]

See also: [[POSIX-sh-Bash-Zsh-and-Fish-Compared]]

## Further reading

- zsh manual, Files and Invocation chapters, https://zsh.sourceforge.io/Doc/Release/Files.html - the authoritative file list and order, and where the manual is looser than the code.
- zsh 5.9 `Src/init.c`, https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/init.c - `run_init_scripts`, `sourcehome`, `source`: the whole policy in about 150 lines.
- zsh 5.9 `Src/builtin.c`, `zexit`, https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/builtin.c - why `.zlogout` needs an interactive login shell and `exec` skips it.
- zsh 5.9 `Src/parse.c`, `try_source_file`, https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/parse.c - the exact `.zwc` freshness rule.
- zsh manual, Options, `RCS`, `GLOBAL_RCS`, `PRIVILEGED`, `SOURCE_TRACE`, https://zsh.sourceforge.io/Doc/Release/Options.html - the options that gate each read.
- POSIX.1-2024 `sh`, ENVIRONMENT VARIABLES, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html - the only startup behavior POSIX specifies (`ENV`).
- dash `src/main.c`, https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c - the minimal reference for the sh branch (`/etc/profile`, `.profile`, `ENV`).
- NVD CVE-2019-20044, https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2019-20044 - the privilege-drop bug that makes `PRIVILEGED` a weaker boundary than it looks.
- MITRE ATT&CK T1546.004, https://attack.mitre.org/techniques/T1546/004/ - startup files as a persistence mechanism.
