---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/options.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/init.c"
  - "https://zsh.sourceforge.io/Doc/Release/Files.html"
  - "https://zsh.sourceforge.io/Doc/Release/Invocation.html"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/main.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/main.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/init.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh.1"
  - "https://raw.githubusercontent.com/magicant/yash/master/yash.c"
  - "https://magicant.github.io/yash/doc/invoke.html"
  - "https://salsa.debian.org/clint/posh/-/raw/master/main.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/session.c"
  - "https://man.openbsd.org/sshd.8"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/login-utils/login.c"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/login-utils/su-common.c"
  - "https://www.sudo.ws/docs/man/sudo.man/"
  - "https://raw.githubusercontent.com/tmux/tmux/master/tmux.1"
  - "https://man7.org/linux/man-pages/man5/crontab.5.html"
  - "https://raw.githubusercontent.com/systemd/systemd/main/man/environment.d.xml"
  - "https://man7.org/linux/man-pages/man8/pam_env.8.html"
  - "https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax"
  - "https://raw.githubusercontent.com/apple-oss-distributions/zsh/main/zprofile"
  - "https://sources.debian.org/data/main/b/bash/5.2.37-2/debian/skel.profile"
  - "https://sources.debian.org/data/main/b/bash/5.2.37-2/debian/skel.bashrc"
  - "https://cveawg.mitre.org/api/cve/CVE-2014-6271"
  - "https://invisible-island.net/xterm/manpage/xterm.html"
  - "https://gitlab.gnome.org/GNOME/gnome-terminal/-/raw/master/src/org.gnome.Terminal.gschema.xml"
  - "https://iterm2.com/documentation-preferences-profiles-general.html"
  - "https://gitlab.gnome.org/GNOME/gdm/-/raw/main/data/Xsession.in"
  - "https://gitlab.gnome.org/GNOME/gdm/-/raw/main/daemon/gdm-wayland-session.c"
---

# Startup File Decision Table

> [!summary] Claim
> A shell chooses its startup files from three facts it computes in its first microseconds (login, interactive, and the name it runs under) plus the variables `ENV`, `BASH_ENV`, and `ZDOTDIR`, and because POSIX standardizes only `ENV`, every family fills the table differently, so portable configuration puts environment in one login file, interactive tuning in one rc file per shell, and nothing in the files that every invocation reads.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the kernel hands a new shell only `argv`, `envp`, and descriptors, so the shell decides "login" (a `-l` option or an `argv[0]` that starts with `-`) and "interactive" (`-i`, or standard input and error on a terminal) itself, and a fixed per-family function then sources a fixed list of files (bash-5.3 shell.c, `run_startup_files`; zsh Src/init.c, `run_init_scripts`; dash src/main.c, `main`).
- Rule: put environment (`PATH`, `EDITOR`, locale) in the login file once, put aliases, prompt, and completion in the interactive rc file, and bridge the two for bash with a guarded `. ~/.bashrc` in `~/.bash_profile`.
- Trap: `bash` as a login terminal never reads `~/.bashrc`, `zsh` reads `~/.zshenv` in every invocation including `zsh -c`, and a non-interactive `ssh host cmd` is neither login nor interactive, so a file that prints or assumes a terminal breaks `scp`, `rsync`, and `git`.
- Portability fact: POSIX defines no login shell and only `ENV` for interactive shells (POSIX.1-2024 XCU sh, `ENV`), ksh93 and mksh default `ENV` to `~/.kshrc` and `~/.mkshrc`, dash and BusyBox ash read nothing without `ENV`, and yash never reads `~/.profile` (measured and read from source, as of 2026-11).
- When not to use it: a script, cron job, CI step, or service must never depend on a startup file; start it with an explicit environment (`env -i`, `bash --noprofile --norc`, or the launcher's own `env:` key).

## Mental model

```mermaid
flowchart TD
  A["execve(shell, argv, envp)<br/>the kernel passes only argv, envp, descriptors"] --> B["shell classifies itself<br/>login: argv0 starts with - or -l<br/>interactive: -i, or stdin and stderr are ttys<br/>name: sh or not"]
  B --> C{"name is sh,<br/>or POSIX mode?"}
  C -- "yes" --> D["sh family<br/>login: /etc/profile, ~/.profile<br/>interactive: file named by ENV"]
  C -- "no, bash" --> E["login: /etc/profile, first of<br/>.bash_profile .bash_login .profile<br/>interactive non-login: .bashrc<br/>non-interactive: BASH_ENV"]
  C -- "no, zsh" --> F["every start: .zshenv<br/>login: .zprofile<br/>interactive: .zshrc<br/>login: .zlogin"]
  C -- "no, ksh93 mksh yash" --> G["login: /etc/profile and ~/.profile<br/>yash: ~/.yash_profile<br/>interactive: ENV, default ~/.kshrc<br/>~/.mkshrc ~/.yashrc"]
  D --> H["read and execute the command<br/>or show the first prompt"]
  E --> H
  F --> H
  G --> H
```

The kernel knows nothing about login shells: `execve(2)` delivers `argv`, `envp`, and open descriptors, and the shell derives everything else.
A launcher marks a login shell by putting `-` in front of the shell's name in `argv[0]` (login(1), sshd without a command, `su -`) or by passing `-l`, and a shell marks itself interactive from `-i` or from its terminals.
Those two bits and the name select a branch: a shell named `sh`, or in POSIX mode, collapses into the narrow standard behavior (profile for login, `ENV` for interactive), while bash, zsh, and the Korn-family shells each keep a private list.
The branches end at the same place, which is why the diagram has one sink: the files are just sourced into the shell before the first command, so anything a file prints, sets, or fails on happens in the user's session or in the remote command's pipe.

## How it works

### What a shell can know at startup

`execve(2)` replaces the process image and gives the new program `argv`, `envp`, and the inherited descriptors, and nothing else; "login shell" is a convention, not a kernel object.
The convention: the program that starts a login shell sets the first character of `argv[0]` to `-`.
macOS login(1) documents it: "by convention, a login session is signalled to the program with a hyphen as the first character of argv[0]" and its default is to add the hyphen (macOS `login(1)`, option `-l`, which on that utility disables the hyphen).
util-linux `login` builds the name with `xasprintf(&buff, "-%.*s", PATH_MAX, basename)` (util-linux login-utils/login.c, `build_shell_argv`).
sshd, when the client gave no command, sets `argv0[0] = '-'` and copies the shell name after it, and when it did give a command, runs `{ shell0, "-c", command }` (OpenSSH session.c, `do_child`).
util-linux `su` with `-l` builds `arg0` as `-` plus the basename of the shell, and passes `-c` and the command otherwise (util-linux login-utils/su-common.c, `run_shell`).
`sudo -i` runs the target user's shell "as a login shell", so "login-specific resource files such as .profile, .bash_profile, or .login will be read", and a command goes through `-c` (sudo man page, option `-i`).
tmux creates a login shell for a new window when `default-command` is empty, which is its default, using `default-shell` (tmux.1, `default-command` and `default-shell`).

Interactivity is computed per shell.
POSIX: a shell is interactive if `-i` is given, or if it reads commands from standard input and "the shell's standard input and standard error are attached to a terminal" (POSIX.1-2024 XCU sh, DESCRIPTION).
dash tests `stdin_istty && isatty(2)` only when no operand and no `-c` made it read standard input (dash src/options.c, `procargs`); BusyBox ash, despite sharing dash's ancestry, tests `isatty(0) && isatty(1)`, standard output rather than standard error (BusyBox shell/ash.c, `procargs`, as of 2026-11); mksh tests `isatty(0) && isatty(2)` (mksh main.c, `main_init`); ksh93 tests `tty_check(0) && tty_check(ERRIO)` and also excludes `-c` and `-t` (ksh93 sh/main.c, `sh_main`).
zsh starts from `opts[INTERACTIVE] = isatty(0) ? 2 : 0` and clears the default when a script operand is given (zsh Src/init.c, `parseopts_setemulate` and `parseargs`), so by source reading zsh consults standard input alone; this was read, not run on a terminal.
Every family treats `-c STRING` as non-interactive unless `-i` is also given, which the lab's `plain` and `i` modes confirm.

### POSIX: the only standard hook is ENV

POSIX.1-2024 has no login shell, no `-l` option (the `sh` synopsis lists `-abCefhimnuvx`), and no `/etc/profile`.
It defines one startup hook, `ENV`, "when and only when an interactive shell is invoked": the value is subjected to parameter expansion, the result "shall be used as a pathname of a file", and the file's commands run "in the current environment" before any interactive command is read (POSIX.1-2024 XCU 2.5.3, `ENV`).
A relative result is unspecified, and `ENV` "shall be ignored if the user's real and effective user IDs or real and effective group IDs are different" (POSIX.1-2024 XCU 2.5.3).
The `sh` page adds that the file "need not be processed if the file can be written by any user other than the user identified by the real (and effective) user ID of the shell process" (POSIX.1-2024 XCU sh, `ENV`); none of the implementations read for this note performs that ownership check.
Everything else, `/etc/profile` and `~/.profile` included, is a historical convention that the shells in the next sections implement independently.

### bash: four branches in run_startup_files()

`run_startup_files()` handles, in order, the remote-shell case, the login chain, the non-interactive case, and the interactive cases (bash-5.3 shell.c, `run_startup_files`).
The full branch-by-branch treatment, including `SHLVL`, `isnetconn()`, and vendor build options, is in [[Bash-Startup-Files-and-Modes]]; this note keeps the decision-table consequences.

- `login_shell < 0 && posixly_correct == 0` (an explicit `-l`, or any login shell when the build defines `NON_INTERACTIVE_LOGIN_SHELLS`, which upstream leaves commented out in config-top.h) runs `execute_profile_file()`: `/etc/profile`, then the first of `~/.bash_profile`, `~/.bash_login`, `~/.profile` that `maybe_execute_file()` reports as found (bash-5.3 shell.c; config-top.h).
- A non-interactive shell that is not named `sh`, not in POSIX mode, and not privileged then reads `BASH_ENV`, and returns; so `bash -l -c cmd` reads both the profile chain and `BASH_ENV` (measured, lab `l` mode).
- An interactive shell with a login `argv[0]` (`login_shell > 0`) takes the chain in the interactive branch (`login_shell && sourced_login++ == 0`) and sets `no_rc`, so `~/.bashrc` is skipped; this is why an interactive login bash never reads `~/.bashrc` unless the profile sources it (bash-5.3 shell.c).
- An interactive non-login shell reads `SYS_BASHRC` (if compiled in) and `~/.bashrc`; a shell named `sh` reads the file named by `ENV` instead, and in POSIX mode only `ENV` (bash-5.3 shell.c, `execute_bashrc_file` and `run_startup_files`).
- The bash manual's own advice for the login case: "typically, your ~/.bash_profile contains the line `if [ -f ~/.bashrc ]; then . ~/.bashrc; fi`" (bash-5.3 doc/bashref.texi, Bash Startup Files).

Because `no_rc` is consulted only where `~/.bashrc` would be read (the remote-shell case and the interactive `~/.bashrc` branch), `--norc` does not stop `ENV` in a bash named `sh`: the lab shows `sh -l -i --norc` still runs `profile` and `ENV`, and only `--noprofile` removes the profile (bash-5.3 shell.c, `run_startup_files`; measured on bash 5.3.15 and 3.2.57).

### zsh: five files and one function

zsh sources, in this order: `/etc/zshenv`, `$ZDOTDIR/.zshenv`; for a login shell `/etc/zprofile`, `$ZDOTDIR/.zprofile`; for an interactive shell `/etc/zshrc`, `$ZDOTDIR/.zshrc`; for a login shell `/etc/zlogin`, `$ZDOTDIR/.zlogin` (zsh manual, Files 5.1; zsh Src/init.c, `run_init_scripts`).
`/etc/zshenv` "cannot be overridden": the `source(GLOBAL_ZSHENV)` call is not guarded by `RCS`, so even `zsh -f` reads it, and the manual says to keep it small because it "is run for all instances of zsh" (zsh manual, Files 5.1).
The options steer the rest: `RCS` unset skips every later file, `GLOBAL_RCS` unset skips the `/etc` ones, and a file in `$ZDOTDIR` can set `GLOBAL_RCS` again (zsh manual, Files 5.1).
`sourcehome()` resolves `ZDOTDIR` at each call and falls back to `HOME`, so `ZDOTDIR` set inside `~/.zshenv` relocates `.zprofile`, `.zshrc`, and `.zlogin` but not `.zshenv` itself; a one-off run (not part of the lab) with `ZDOTDIR` assigned in `~/.zshenv` printed `zshenv@home zprofile@zd zshrc@zd zlogin@zd` (zsh Src/init.c, `sourcehome`; measured on 5.9.2, as of 2026-11-29).

A different `else` branch runs when the emulation is `sh` or `ksh`: it reads `/etc/profile` for a login shell, then, when not privileged, `~/.profile` (from `HOME`, never `ZDOTDIR`) for a login shell and the file named by `ENV` for an interactive one, after parameter expansion and command substitution on the value (`singsub`) (zsh Src/init.c, `run_init_scripts`).
That branch has no `RCS` test, so `zsh --emulate sh -f -l -i` still reads `profile` and `ENV`, while native `zsh -f` reads nothing in `$HOME` (measured).
The manual requires `--emulate` to come first among the options (zsh manual, Invocation 4.1), which the lab respects by building `zsh --emulate sh -l -i -c BODY`.
A privileged zsh (`getuid() != geteuid() || getgid() != getegid()`) skips every file under `$HOME` and reads `/etc/suid_profile` in the `sh` branch (zsh Src/init.c, `parseopts_setemulate` and `run_init_scripts`).
Any of the files may be pre-compiled with `zcompile` and then the `.zwc` is used when it is newer (zsh manual, Files 5.2).

### The sh family: dash, BusyBox ash, mksh, ksh93, posh

dash and BusyBox ash share one shape: `login = procargs(argv)` is true when `argv[0]` starts with `-` or `-l` was given; a login shell reads `/etc/profile` then `$HOME/.profile` (BusyBox only when `HOME` is set); then, if the shell is interactive, the value of `ENV` is read (dash src/main.c, `main`; dash src/options.c, `procargs` and `options`; BusyBox shell/ash.c, `ash_main` and `procargs`).
`read_profile()` runs the name through `expandstr()`, so the file name undergoes parameter expansion, command substitution, and arithmetic expansion, not just the parameter expansion POSIX requires (dash src/main.c, `read_profile`; BusyBox shell/ash.c, `read_profile` with `DQSYNTAX`).
Both compile out the real-versus-effective ID test on Linux: the condition is `#ifndef linux getuid() == geteuid() && getgid() == getegid() #endif iflag`, so on Linux `iflag` alone decides (dash src/main.c; BusyBox shell/ash.c).
Neither has a default rc file: with `ENV` unset the interactive shell reads nothing.

mksh reads `/etc/profile` for a login shell (the `MKSH_SYSTEM_PROFILE` path), then, unless privileged, `$HOME/.profile` for a login shell, and for an interactive shell `substitute("${ENV:-~/.mkshrc}", DOTILDE)`, so `ENV` unset means `~/.mkshrc` (mksh main.c, `main_init`).
Its manual states that a privileged shell "processes only the suid profile" (mksh.1, Startup files).
Login is `argv[0]` starting with `-` (also checked on the basename) or `-l` (mksh main.c, `kshname_islogin`; mksh.1, option `-l`).

ksh93 sources `/etc/profile` and the files in `sh.login_files`, which is just `$HOME/.profile`, for a login shell; then, if the `rc` option is on and the shell is neither `-n` nor privileged, it reads the file named by `ENV` (after `/etc/ksh.kshrc` when built with `SHOPT_SYSRC`, unless `ENV` begins with `/./` or `././`) (ksh93 sh/main.c, `sh_main`; sh/init.c).
The `rc` option "is on by default for interactive shells" and `--norc` turns it off, and the default of `ENV` is `$HOME/.kshrc`, set in `sh/init.c` when `ENV` is empty (ksh93 sh.1, option `-E`, and ENV; ksh93 sh/init.c).
A build with `SHOPT_REMOTE=1` also turns on `rc` when standard input is a socket (ksh93 sh/main.c).

yash runs a profile only when `is_login_shell && !posixly_correct && !options.noprofile`, where `is_login_shell` is `argv[0]` starting with `-` or `-l`, and its profile is `$XDG_CONFIG_HOME/yash/profile`, `~/.config/yash/profile`, or `~/.yash_profile`; an interactive shell reads the corresponding `rc`, falling back to `~/.yashrc` and then to `initialization/default` found in `YASH_LOADPATH`, and in POSIX mode `$ENV` instead (yash yash.c, `main`, `execute_profile`, `execute_rcfile`).
Its manual says "Yash never automatically reads /etc/profile, /etc/yashrc, nor ~/.profile" (yash invoke documentation).
Started as `sh`, yash is in POSIX mode, so it skips the profile and reads only `ENV` when interactive.

posh reads `/etc/profile` and `~/.profile` for a login shell, and the `ENV` block sits in the `else` of that test inside `#ifdef SILLY_FEATURES`, so a normal posh build reads no rc file at all (posh main.c, `main`; measured in the shell matrix by the vault's bash startup lab, as of 2026-11).

### Where the launchers put you: the table that matters in practice

Every row is a `(login, interactive)` pair produced by a launcher, not by the shell.

| Launcher | `argv` the shell sees | login | interactive | Source |
|---|---|---|---|---|
| Console login, `login(1)` | `-bash` | yes | yes (on a tty) | util-linux login.c, `build_shell_argv`; macOS `login(1)` |
| `ssh host` | `-bash` | yes | yes (with a pty) | OpenSSH session.c, `do_child` |
| `ssh host cmd`, and `scp`, `rsync -e ssh`, `git` over ssh | `bash -c cmd` | no | no | OpenSSH session.c; sshd.8 "All commands are run under the user's login shell" |
| `su user`, `su - user` | `bash`, `-bash` | no, yes | yes on a tty, no with `-c` | util-linux su-common.c, `run_shell`; macOS `su(1)` option `-l` |
| `sudo -i [cmd]`, `sudo -s [cmd]` | login shell, plain shell; `-c` for a command | yes, not claimed | no with a command | sudo man page, `-i` and `-s` |
| cron job line | `/bin/sh -c line` | no | no | crontab(5): "SHELL is set to /bin/sh" |
| New tmux pane | shell as a login shell | yes | yes | tmux.1, `default-command` |
| GitHub Actions `shell: bash` | `bash --noprofile --norc -eo pipefail {0}` | no | no | GitHub Actions workflow syntax, `shell` |
| `#!/bin/bash` script | `bash script` | no | no | POSIX XCU sh |
| Graphical session, launchd, systemd user manager | no shell involved | n/a | n/a | systemd environment.d(5); pam_env(8) |

Terminal emulators decide for themselves whether a new tab is a login shell, and the four common defaults differ:
- macOS Terminal.app starts `login -pf USER`, whose child is `-zsh`, so a new window is a login shell (observed in `ps` on the macOS host, as of 2026-11; macOS `login(1)` adds the hyphen by default).
- iTerm2's default profile sets `Custom Command` to `No`, and its documentation says that with the login shell choice "login is invoked" (iTerm2 `DefaultBookmark.plist`; iTerm2 profiles documentation, Command).
- GNOME Terminal's `login-shell` key defaults to `false`, so a new tab is a non-login shell (gnome-terminal `org.gnome.Terminal.gschema.xml`).
- xterm's `loginShell` resource defaults to "false", and `-ls` and `loginShell` are ignored when `-e` is given (xterm(1)).

Check with `shopt -q login_shell` in bash or `[[ -o login ]]` in zsh instead of assuming, because a profile or an administrator can change any of these.

The same table for the two big families, keyed by the pair, is what the lab measures; for `ssh host cmd` the answers are "bash: `BASH_ENV` only, or `~/.bashrc` in builds that define `SSH_SOURCE_BASHRC`" and "zsh: `.zshenv`".
sshd documents that "commands are run under the user's login shell as specified in the system password database", `~/.ssh/environment` is read when permitted, and `~/.ssh/rc` or `/etc/ssh/sshrc` runs before the shell starts (sshd.8, LOGIN PROCESS).
cron sets `SHELL` to `/bin/sh` and `HOME` and `LOGNAME` from the passwd entry, lets a crontab override `HOME` and `SHELL`, and runs the line with `/bin/sh` or the crontab's `SHELL`, so a crontab line reads nothing under dash and, with `SHELL=/bin/bash`, only `BASH_ENV` (crontab(5); lab `plain` mode).
GitHub's documented command for an explicit `shell: bash` is `bash --noprofile --norc -eo pipefail {0}`, which is the vendor choosing the hermetic form for the reason in the TL;DR.

### macOS and Debian system files that join the table

Apple's `/etc/zprofile` is a login-shell file whose body is `export LANG=C.UTF-8` when `LANG` is empty and `eval \`/usr/libexec/path_helper -s\`` (apple-oss-distributions/zsh `zprofile`); `/etc/profile` does the same `path_helper` call for sh-family login shells and then sources `/etc/bashrc` when `BASH` is set (read on the macOS host, as of 2026-11).
So on macOS every login shell, zsh or bash, has its `PATH` rewritten before the user's login file runs (for zsh, after `.zshenv` and before `.zprofile`); the full mechanism is in [[PATH-Management-and-path_helper]], and the effect is measured below.
Debian's skeleton `~/.profile` states "This file is not read by bash(1), if ~/.bash_profile or ~/.bash_login exists" and sources `~/.bashrc` when `BASH_VERSION` is set, and its skeleton `~/.bashrc` begins with `case $- in *i*) ;; *) return;; esac` (Debian bash 5.2.37-2 debian/skel.profile and debian/skel.bashrc).
Those two skeleton files are the bridge in the other direction: `.profile` pulls in `.bashrc`, and `.bashrc` refuses to do anything non-interactively.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Startup hooks POSIX defines | 1 (`ENV`, interactive only); no login shell, no `-l` | POSIX.1-2024 XCU sh and 2.5.3 |
| Files a login bash executes | at most 2: `/etc/profile` plus the first of 3 candidates | bash-5.3 shell.c, `execute_profile_file` |
| Files native zsh can read for one login interactive start | 8 (4 in `/etc`, 4 in `$ZDOTDIR`), plus 2 on exit | zsh manual, Files 5.1 |
| Files dash and BusyBox ash read for a login interactive start | 3 (`/etc/profile`, `~/.profile`, `ENV`) | dash src/main.c; BusyBox shell/ash.c |
| Files a login interactive ksh93 can read | 4 (`/etc/profile`, `~/.profile`, `/etc/ksh.kshrc`, `ENV`) | ksh93 sh/main.c |
| Reads of `.zshenv` for 1 outer `zsh -c` that starts 3 more | 4 (one per invocation) | lab `nested` mode, measured |
| Reads of `BASH_ENV` for the same shape in bash | 4 (the variable is exported and inherited) | lab `nested` mode, measured |
| Mean start time, `zsh -c :` and `zsh -f -c :` | 6.46 ms and 6.22 ms (N=100 each, macOS host, one run) | measured here, 2026-11-29 |
| Mean start time, `bash -c :` (5.3) and `bash --noprofile --norc -c :` | 6.9 to 10.1 ms and 7.0 to 9.5 ms (4 runs of N=100 each), so no difference beyond noise | measured here, 2026-11-29 |
| Mean start time, `dash -c :` and macOS `/bin/bash -c :` | 3.2 to 5.1 ms and 2.9 to 4.3 ms (4 runs of N=100 each) | measured here, 2026-11-29 |
| Mean start time, `zsh -i -c :` with this host's real rc files | 224.04 ms | measured here; depends entirely on the user's `~/.zshrc` and `/etc/zshrc` |
| `PATH=/custom/bin:/usr/bin:/bin` through `path_helper -s` | 15 entries, `/custom/bin` last | measured on the macOS host, 2026-11-29 |
| Lab coverage | 12 tests, passing under 7 local configurations (bash 5.3.15, bash 3.2.57, zsh 5.9.2, `zsh --emulate sh`, Homebrew dash, macOS ksh93u+ 2012, `/bin/sh` as bash 3.2 in POSIX mode) | measured here; the shell matrix runs the rest |

The start-time rows say that startup files cost nothing until they do: the system and empty-profile cost is a few milliseconds, and a real interactive configuration costs about 35 times more (224.04 ms against 6.46 ms; a rerun of 20 starts gave 258 ms against 6.2 ms), which is the budget [[Prompt-Design-and-Performance]] works against.
The numbers came from loops of 100 runs per command with `bash`'s `EPOCHREALTIME`, one loop for each zsh row and four for each bash and dash row, and the means of repeated bash and dash loops moved by up to 50 percent, so they show scale and not a benchmark.

## Portability

Rows are shells; each cell is the trace of files the lab prints for that mode, and the last column says on what the cell rests.
"profile" is `/etc/profile` then `~/.profile`; only the per-user and `ENV` files are traced, because the system files in `/etc` are the same set of names.

| Shell | `-c` | `-i` | `-l -c` | `-l -i` | `-i`, `ENV` unset | Started as `sh`, `-l -i` | Off switch | Basis |
|---|---|---|---|---|---|---|---|---|
| POSIX sh | nothing | `ENV` | no `-l` option | no login concept | not specified | n/a | none | POSIX.1-2024 XCU sh |
| bash 5.3 and 3.2 | `BASH_ENV` | `.bashrc` | first-of chain, then `BASH_ENV` | first-of chain only | `.bashrc` | profile, `ENV` | `--noprofile`, `--norc` | lab, 5.3.15 and 3.2.57 |
| bash named `sh` | nothing | `ENV` | profile | profile, `ENV` | nothing | profile, `ENV` | `--noprofile` skips profile; `--norc` does not skip `ENV` | lab, `/bin/sh` is 3.2.57 |
| zsh 5.9 | `.zshenv` | `.zshenv`, `.zshrc` | `.zshenv`, `.zprofile`, `.zlogin` | all four | `.zshenv`, `.zshrc` | profile, `ENV` | `-f` | lab, 5.9.2 |
| zsh `--emulate sh` | nothing | `ENV` | profile | profile, `ENV` | nothing | profile, `ENV` | `-f` skips nothing | lab, 5.9.2 |
| dash | nothing | `ENV` | profile | profile, `ENV` | nothing | profile, `ENV` | none in main.c; `-f` is noglob (lab) | lab (Homebrew dash); dash src/main.c |
| ksh93 | nothing | `ENV` | profile | profile, `ENV` | `.kshrc` | profile, `ENV` | `--norc` | lab, macOS ksh93u+ 2012; ksh93 sh.1 and sh/init.c for u+m |
| mksh | nothing | `ENV` | profile | profile, `ENV` | `.mkshrc` | profile, `ENV` | not checked | mksh main.c, `main_init` (source reading) |
| yash | nothing | `.yashrc` | `.yash_profile` | both | `.yashrc` | `ENV` only | `--noprofile`, `--norcfile` | yash.c (source reading); yash invoke docs |
| posh | nothing | nothing | profile | profile | nothing | profile | not checked | posh main.c (source reading); vault bash startup lab |
| BusyBox ash | nothing | `ENV` | profile | profile, `ENV` | nothing | profile, `ENV` | none in ash_main(); `-f` is noglob | BusyBox shell/ash.c (source reading) |

Cells marked "source reading" are derived from the functions named in the Basis column, which were re-read against the current upstream sources (mksh main.c `main_init`, yash.c `main` and `execute_rcfile`, posh main.c `main`, BusyBox shell/ash.c `ash_main`, ksh93 sh/main.c `sh_main`, as of 2026-11); the shell matrix has not yet run this lab for mksh, yash, posh, and BusyBox.
The 22-test [[Bash-Startup-Files-and-Modes]] lab already measured the `-c`, `-i`, and `-l -c` columns for those four in the matrix (as of 2026-11), which agrees with the table.
Two cells use shell-specific syntax to be careful about: native zsh does not word-split an unquoted `$var`, so the probe never relies on it, and mksh parses a whole script before running it, so the probe contains no mksh-specific constructs.

Utilities and launchers differ in ways that matter for the table:

| Tool | GNU or util-linux | BSD and macOS | BusyBox | uutils |
|---|---|---|---|---|
| `login` | `-` plus the shell basename in `argv[0]` (login.c) | hyphen by default; `-l` removes it (`login(1)`) | not checked here | not checked here |
| `su -l` and `su -` | login shell via `-` in `argv[0]` (su-common.c) | simulates a full login and resets `PATH` to `/bin:/usr/bin` (`su(1)`) | not checked here | not checked here |
| `env -i NAME=VALUE cmd` | used by the lab | used by the lab | used by the lab | not checked here |
| `mktemp -d TEMPLATE`, `ln -s` | used by the lab | used by the lab | used by the lab | not checked here |

The lab uses only `env -i`, `mktemp -d`, `ln -s`, and `sed -n` with POSIX-defined forms, so the utility rows describe the forms the lab depends on and not a survey.
macOS `login -l` means "not a login session", while macOS and util-linux `su -l` mean "simulate a login": the same letter inverts between the two commands.

## Worked example

The [lab](../labs/21-startup-file-decision-table/) builds a sandbox `HOME` in which every startup file of every shell appends its own name to a trace file, starts the shell under `env -i` in one of nine modes, and prints which files ran.
`decision-probe.sh MODE SHELL [SHELL_ARG...]` runs the modes `plain`, `i`, `l`, `li`, `argv0-i`, `noenv-i`, `zdotdir`, `nested`, and `sh-li`; `launch.c` supplies a chosen `argv[0]`; `decision.bats` asserts one exact arm per shell family.

Simplified excerpt of `decision-probe.sh` (the mode handling and the nested-shell body are omitted):

```sh
# tag_file PATH TAG: write a startup file that appends TAG to the trace.
tag_file() {
  printf '%s\n' "printf '%s\\n' $2 >>'$trace'" >"$1"
}

for name in profile bash_profile bash_login bashrc zshenv zprofile zshrc zlogin \
  kshrc mkshrc yashrc yash_profile; do
  tag_file "$home/.$name" "$name"
done
tag_file "$sandbox/env.sh" ENV
tag_file "$sandbox/bash_env.sh" BASH_ENV

# the command the shell runs: it computes what it reports from $-
body='case $- in *i*) i=yes ;; *) i=no ;; esac
printf "%s\n" "interactive=$i"'

set -- env -i "PATH=$PATH" "HOME=$home" "ENV=$sandbox/env.sh" "BASH_ENV=$sandbox/bash_env.sh" \
  "$shell" -l -i -c "$body"
(cd "$home" && exec "$@") >"$sandbox/out" 2>"$sandbox/err" </dev/null
```

Simplified excerpt of the decisive test (`decision.bats`): the whole table is one `case` per family, and this one proves that `argv[0]` login and `-l` are the same login shell.

```bash
@test "argv[0] starting with a dash makes the same login shell as -l" {
  probe li
  [ "$status" -eq 0 ]
  local with_l=${lines[0]}
  check argv0-i
  [ "${lines[0]}" = "$with_l" ]
}
```

Output captured on the macOS host (bash 5.3.15, zsh 5.9.2, Homebrew dash), 2026-11-29; every run printed `status: 0`, and the trace lines are what the tests assert:

```text
$ ./decision-probe.sh li bash
trace: bash_profile
body: interactive=yes
status: 0
$ ./decision-probe.sh li zsh
trace: zshenv zprofile zshrc zlogin
body: interactive=yes
status: 0
$ ./decision-probe.sh li dash
trace: profile ENV
body: interactive=yes
status: 0
$ ./decision-probe.sh nested zsh
trace: zshenv zshenv zshenv zshenv
body: interactive=no
status: 0
```

The four traces for each mode, as captured:

| Mode | bash 5.3.15 | zsh 5.9.2 | dash |
|---|---|---|---|
| `plain` (`-c`) | `BASH_ENV` | `zshenv` | `-` |
| `i` (`-i -c`) | `bashrc` | `zshenv zshrc` | `ENV` |
| `l` (`-l -c`) | `bash_profile BASH_ENV` | `zshenv zprofile zlogin` | `profile` |
| `li` (`-l -i -c`) | `bash_profile` | `zshenv zprofile zshrc zlogin` | `profile ENV` |
| `argv0-i` | `bash_profile` | `zshenv zprofile zshrc zlogin` | `profile ENV` |
| `nested` | `BASH_ENV` x4 | `zshenv` x4 | `-` |

Read the table by columns.
bash and zsh disagree in exactly the interactive login row: bash stops after the profile chain and zsh runs all four files, so a zsh user never needs the bridge and a bash user always does.
dash is the POSIX column: login adds `profile`, interactive adds `ENV`, and a plain `-c` adds nothing.
`argv0-i` equals `li` in every column, which is the proof that `login(1)` and `sshd` produce a login shell with nothing but a hyphen.
`nested` is the failure the TL;DR warns about: an environment variable that names a file (`BASH_ENV`) or a file read by every invocation (`.zshenv`) is paid once per process in the tree, not once per session.

The bridge, as the lab runs it with `PROBE_BRIDGE=1`, gives bash `bash_profile bashrc` for `li`, `bashrc` for `i`, and `bash_profile BASH_ENV` for `l`, so `.bashrc` runs once for a login terminal and not for `bash -l -c`; every other family reads no `~/.bash_profile`, so the bridge changes nothing there.

## Pitfalls

The startup probe identifies the `-c` command's output by a marker because Debian's BusyBox ash can print an interactive banner on standard output.

> [!warning] A login bash never reads ~/.bashrc
> Trigger: aliases, `PS1`, and completion live in `~/.bashrc`, and the shell is started as an interactive login shell (a console login, `ssh host`, `sudo -i`, `su -`, a tmux pane).
> Symptom: the settings are missing in that shell and present in a new non-login terminal.
> Fix: have `~/.bash_profile` source `~/.bashrc` behind a `case $- in *i*)` guard, as the bash manual suggests (bash-5.3 doc/bashref.texi, Bash Startup Files); the lab's bridge run shows `bash_profile bashrc` once for `-l -i` and no `bashrc` for `-l -c`.

> [!warning] ~/.bash_profile shadows ~/.profile
> Trigger: an installer or a one-line `echo >> ~/.bash_profile` creates the file on a system whose `PATH` and locale settings live in `~/.profile`.
> Symptom: login shells lose `PATH` entries and variables with no error, because bash executes only the first existing and readable of the three candidates (bash-5.3 shell.c, `execute_profile_file`); Debian's skeleton `.profile` says it "is not read by bash(1), if ~/.bash_profile or ~/.bash_login exists".
> Fix: keep one personal login file, or make `~/.bash_profile` source `~/.profile` and then `~/.bashrc` for interactive shells.

> [!warning] Output or terminal assumptions in a file every invocation reads
> Trigger: `~/.zshenv` (read by every `zsh`, including `zsh -c`), or `~/.bashrc` on bash builds with `SSH_SOURCE_BASHRC` (Debian and nix builds were measured in the vault's bash startup lab), prints a banner, runs `stty`, or calls `tput`.
> Symptom: `ssh host cmd`, `scp`, `rsync -e ssh`, and `git` over ssh fail or hang, because the remote command is `shell -c cmd` and its output stream starts with the file's text (OpenSSH session.c, `do_child`; zsh manual, Files 5.1: `/etc/zshenv` "is run for all instances of zsh").
> Fix: start the file with `case $- in *i*) ;; *) return;; esac` (bash, as Debian's skeleton does) or `[[ -o interactive ]] || return` (zsh), and keep `.zshenv` to idempotent, silent assignments.

> [!warning] Every nested shell pays the startup cost again
> Trigger: `BASH_ENV` exported in a profile, or a heavy `.zshenv`, and a script that starts several shells (a `Makefile` recipe, a loop calling `bash -c`, `zsh -c` in a pipeline).
> Symptom: the lab's `nested` mode shows four reads for one outer shell and three children, so the file runs once per process, and a 1 s file costs 4 s.
> Fix: do not export `BASH_ENV`, move interactive work to `.zshrc`, and guard heavy work with a `__ETC_ZSHRC_SOURCED`-style once-only variable like the one nix-darwin's generated `/etc/zshrc` uses (read on the macOS host).

> [!warning] PATH set in .zshenv is reordered by macOS path_helper
> Trigger: `export PATH=/custom/bin:$PATH` in `~/.zshenv` on macOS, then a login shell (a new terminal window, a tmux pane, `zsh -l`).
> Symptom: `/custom/bin` moves behind the system directories, so a Homebrew or project tool loses to `/usr/bin`; measured: `PATH=/custom/bin:/usr/bin:/bin` through `path_helper -s` yielded 15 entries with `/custom/bin` last, because Apple's `/etc/zprofile` runs `eval \`/usr/libexec/path_helper -s\`` after `.zshenv` (apple-oss-distributions/zsh `zprofile`).
> Fix: put `PATH` edits in `~/.zprofile`, which runs after `/etc/zprofile`, or in `.zshrc` with `typeset -U path`; see [[PATH-Management-and-path_helper]].

> [!warning] tmux starts a login shell in every pane
> Trigger: tmux with the default empty `default-command` (tmux.1, `default-command`), started from a terminal whose `PATH` was already adjusted.
> Symptom: every new window and pane re-runs the login chain, so `/etc/profile`, `path_helper`, and `~/.profile` run again, entries are duplicated or reordered, and the pane differs from the shell that launched tmux.
> Fix: make `~/.profile` idempotent (test before prepending), or set `default-command` to a non-login shell where that is acceptable.

> [!warning] -f and --norc mean different things in different shells
> Trigger: a wrapper uses `-f` to "skip startup files", or `--norc` to get a clean `sh`.
> Symptom: `-f` skips every `$HOME` file only in native zsh; in dash, mksh, ksh93, BusyBox ash, bash, and posh it is noglob, and in `zsh --emulate sh` the sh branch has no `RCS` test, so the profile and `ENV` still run; a bash named `sh` ignores `--norc` for `ENV` (the lab's off-switch test measures zsh, `zsh --emulate sh`, dash, ksh93, and the bash switches; for mksh, BusyBox ash, and posh it follows from POSIX `set -f` and from the absence of any skip test in their `main()` code).
> Fix: use the shell's own switch (`zsh -f`, `bash --noprofile --norc`, `yash --noprofile --norcfile`, `ksh --norc`), and for the sh family unset `ENV` and use `env -i`.

> [!warning] su and sudo without the login flag keep the caller's environment
> Trigger: `su user -c cmd` or `sudo -s` where the script assumed the target user's profile ran.
> Symptom: `PATH`, `HOME` handling, and variables come from the caller, not from the target's profile; only `su -`/`su -l` and `sudo -i` are documented to start the target's shell as a login shell (util-linux su-common.c, `run_shell`; sudo man page, `-i`).
> Fix: use the login forms when the target's environment is the point, and state the environment explicitly otherwise.

> [!warning] Variables exported in a shell file are invisible to graphical sessions and services
> Trigger: `export EDITOR=vim` in `~/.profile`, expected in an app launched from the desktop or from a systemd user service.
> Symptom: the app does not see it, because no shell is involved; the systemd user manager reads `~/.config/environment.d/*.conf` instead, and PAM applications read `/etc/environment` through `pam_env` (systemd environment.d(5); pam_env(8)).
> Fix: put session-wide variables in the layer that starts the session; display managers differ on whether they source `~/.profile` themselves: GDM's `Xsession` script is "not run as a login shell", so it sources `/etc/profile`, `~/.profile`, `/etc/xprofile`, and `~/.xprofile` for X11 sessions, while `gdm-wayland-session.c` parses the session command with `g_shell_parse_argv` and has no profile step (GDM `data/Xsession.in` and `daemon/gdm-wayland-session.c`, as of 2026-11); other display managers were not checked.

> [!warning] ENV and BASH_ENV are code that the environment can name
> Trigger: a service passes an attacker-influenced environment to a shell, or CVE-2014-6271-style imports run before any file.
> Symptom: `ENV` or `BASH_ENV` set to a path or to `$(command)` runs that code at startup, because bash expands `BASH_ENV` with `expand_string_unsplit_to_string(..., Q_DOUBLE_QUOTES)` and dash and BusyBox expand `ENV` through `expandstr()` (bash-5.3 shell.c, `execute_env_file`; dash src/main.c, `read_profile`); CVE-2014-6271 recorded bash through 4.3 running "trailing strings after function definitions in the values of environment variables" before any startup file.
> Fix: scrub the environment (`env -i` or an allow list) at every trust boundary; see [[BASH_ENV-and-ENV]] and [[Shellshock]].

## Security and robustness

Startup files are code that runs with the user's full privileges at the start of every matching shell, and the file names are fixed, so anyone who can write `~/.bash_profile`, `~/.zshenv`, or a directory on the path to them owns the account's next shell; the same goes for `/etc/profile` and `/etc/zshenv` for every user.
The privileged-shell rules differ and are worth knowing as a list.
bash with unequal effective and real IDs and no `-p` reads no startup files and ignores `SHELLOPTS`, `BASHOPTS`, `CDPATH`, and `GLOBIGNORE` (bash-5.3 doc/bashref.texi, Bash Startup Files).
zsh sets `PRIVILEGED` when the real and effective IDs differ, and the `unset(PRIVILEGED)` guards then skip every `$HOME` file (zsh Src/init.c, `run_init_scripts`).
mksh and ksh93 skip `~/.profile` and `ENV` when privileged and read the suid profile instead (ksh93 only when it is also interactive), after `/etc/profile` for a login shell (mksh.1, Startup files; mksh main.c, `main_init`; ksh93 sh/main.c, `sh_main`).
yash reads no startup file at all when the real and effective user or group IDs differ (yash invoke documentation; yash.c, `main`).
dash and BusyBox ash on Linux skip the ID test and decide on `iflag` alone, although POSIX requires `ENV` to be ignored when the IDs differ (dash src/main.c; BusyBox shell/ash.c; POSIX.1-2024 XCU 2.5.3), so never make a dash or BusyBox ash binary set-user-ID.

Robustness rules that follow from the mechanism:

- A startup file runs inside the shell's own state, so a bare `exit`, `set -e`, or `exec` in it affects the whole session or command; never put `exec zsh` or `set -e` in `~/.profile` or `~/.bashrc`, and never leave `set -u` on after the file ends.
- Guard anything interactive: aliases are not expanded in a non-interactive bash unless `expand_aliases` is set (bash-5.3 doc/bashref.texi, Aliases), and terminal commands fail with no terminal.
- Make the login file idempotent, because nested login shells (`su -`, tmux panes, `zsh -l` inside a terminal) run it again; test before prepending to `PATH`.
- Keep secrets out of exported variables in startup files: every child process inherits them, and `/proc/PID/environ` shows them to the same user (see [[Secrets-in-argv-env-and-History]]).
- Treat an unreadable file as an outage: bash stops its login chain on a non-zero return from `maybe_execute_file()`, and the lab note on [[Bash-Startup-Files-and-Modes]] shows that a mode-000 `~/.bash_profile` hides `~/.profile`.

## The principal's view

The decision is not "which file" but "which contract": interactive use, login environment, and non-interactive automation have different requirements, and startup files serve only the first two.
My default for a fleet that must work on macOS and Linux with bash and zsh is:

1. One POSIX-syntax `~/.profile` (or a generated equivalent) holds the environment: `PATH` built idempotently, `EDITOR`, `LANG`, tool homes.
2. `~/.bash_profile` is a bridge that sources `~/.profile` and, behind an interactive guard, `~/.bashrc`; `~/.zprofile` sources the same environment, and `~/.zshrc` and `~/.bashrc` hold only interactive things.
3. `~/.zshenv` stays nearly empty (at most `ZDOTDIR` and silent, idempotent assignments that remote `zsh -c` commands truly need), because it is the one file every zsh invocation reads (zsh manual, Files 5.1).
4. Anything with a contract, such as cron, CI, a container entrypoint, a service, or an AI agent's tool shell, gets an explicit environment from its own mechanism (`env:` in a workflow, `Environment=` in a unit, `ENV` in an image), plus `bash --noprofile --norc` or `env -i` where the shell might read files, as GitHub's runner does.
5. A GUI app gets its environment from `environment.d`, `pam_env`, or launchd, not from a shell file.

The trade-off is that the bridge makes `.profile` the single source of truth and requires it to be POSIX-clean, at the cost of giving up zsh-only syntax in the shared file and of running the login chain again in every tmux pane.
The alternative of keeping `PATH` in `.zshenv` makes remote `zsh -c` commands see it, but costs a read per process (4 reads for 1 outer and 3 nested in the lab) and, on macOS, gets reordered by `path_helper` in login shells.
Use a different tool when the environment must be reproducible across many machines (a dotfiles manager or Nix home-manager generates these files from one source: [[Dotfiles-Managers]], [[Nix-home-manager]]), when it varies per directory ([[direnv]]), and when the work is a script (write it to set what it needs, test it under `env -i`, and never depend on a user's rc file).

## Interview questions

> [!question] L5: Why does an alias in `~/.bash_profile` appear after `bash -l` but not in a new interactive `bash`, and how do you fix it?
>
> > [!success]- Answer
> > `~/.bash_profile` is read only by login shells.
> > A new interactive non-login `bash` reads `~/.bashrc` instead.
> > Move the alias to `~/.bashrc`, and make `~/.bash_profile` source `~/.bashrc` behind an interactive guard for login terminals.
> >
> > Follow-up: Why does the interactive login shell not read `~/.bashrc` on its own?

> [!question] L5: Why does `ssh host 'echo $PATH'` print a different `PATH` from `echo $PATH` typed after `ssh host`?
>
> > [!success]- Answer
> > `ssh host` with no command starts the shell as a login shell, with `-` in front of its name in `argv[0]`, and it is interactive on a terminal, so it runs the profile chain.
> > `ssh host cmd` runs `shell -c cmd`, which is neither login nor interactive.
> > bash then reads only `BASH_ENV`, or `~/.bashrc` on builds with `SSH_SOURCE_BASHRC`, and zsh reads only `~/.zshenv`.
> >
> > Follow-up: Which build option changes what a non-interactive remote bash reads?

> [!question] L5: Predict the output of `zsh -l -c 'echo body'` and of `zsh -i -c 'echo body'`.
>
> `HOME` holds `.zshenv`, `.zprofile`, `.zshrc`, and `.zlogin`, each containing `echo NAME` with its own name.
> No system files exist.
>
> > [!success]- Answer
> > `zsh -l -c 'echo body'` prints `zshenv`, `zprofile`, `zlogin`, then `body`, one per line.
> > `.zshrc` is skipped because the shell is not interactive.
> > `zsh -i -c 'echo body'` prints `zshenv`, `zshrc`, then `body`, because it is interactive but not login.
> >
> > Follow-up: Where does `.zlogin` run relative to `.zshrc` for `zsh -l -i`, and how does bash's order differ?

> [!question] L6: Debug this: why did login shells lose `~/.local/bin` and their aliases?
>
> An installer ran `echo 'export FOO=1' >> ~/.bash_profile` on a Debian box.
>
> ```sh
> $ cat ~/.profile          # unchanged, sets PATH and sources ~/.bashrc
> $ cat ~/.bash_profile     # new
> export FOO=1
> ```
>
> > [!success]- Answer
> > The file did not exist before, so bash used `~/.profile`; now `~/.bash_profile` exists and bash reads only the first of `~/.bash_profile`, `~/.bash_login`, `~/.profile`.
> > `~/.profile` is never read, so its `PATH` and its `. ~/.bashrc` are skipped.
> > Fix by making `~/.bash_profile` start with `. ~/.profile`, which Debian's skeleton comment warns about.
> >
> > Follow-up: How would you make the installer safe without editing a file it does not own?

> [!question] L6: Why does a `printf` in `~/.zshenv` break `scp` and `git pull` over ssh, and what do you allow in that file?
>
> > [!success]- Answer
> > Remote `scp` and `git` start `zsh -c command` through sshd, and zsh reads `~/.zshenv` in every invocation, including that one.
> > The printed text lands on the stream before the protocol data, so the client sees garbage.
> > Allow only silent, idempotent assignments, and guard everything else with `[[ -o interactive ]] || return`.
> >
> > Follow-up: Does `zsh -f` avoid `/etc/zshenv` too?

> [!question] L6: Why does `sh -l -i --norc` run `ENV` when bash is the `sh`?
>
> > [!success]- Answer
> > bash sets `no_rc` for a login shell and `--norc` sets the same variable.
> > The only branch that tests `no_rc` is the `~/.bashrc` branch, and a shell named `sh` takes the `ENV` branch, which does not test it.
> > Only `--noprofile` removes the profile, and only unsetting `ENV` stops `ENV`.
> >
> > Follow-up: How do you start a bash that reads no file at all, named `sh` or not?

> [!question] L7: Design the environment for 500 machines, macOS and Linux, bash and zsh users, where `PATH` must be identical in terminals, tmux, cron, a desktop app, and CI.
>
> > [!success]- Answer
> > Generate one source of truth with a dotfiles manager or Nix home-manager, and render per-context outputs from it.
> > Terminals and tmux get `~/.profile` plus the bash and zsh bridges, made idempotent because tmux re-runs the login chain.
> > Cron, systemd units, and CI get an explicit `PATH` in their own configuration, because they read no profile.
> > Desktop apps get it from `environment.d` or launchd, because no shell runs.
> >
> > Follow-up: What breaks if someone puts `PATH` only in `~/.zshenv` on macOS?

> [!question] L7: POSIX says `ENV` "shall be ignored" when real and effective IDs differ, so what do dash, BusyBox ash, and zsh do?
>
> > [!success]- Answer
> > Both compile the ID comparison out on Linux (`#ifndef linux`), so they read `ENV` whenever they are interactive.
> > zsh sets `PRIVILEGED` when the real and effective user or group IDs differ and then skips every `$HOME` file and `ENV`, reading `/etc/suid_profile` in its sh branch.
> > The consequence is that a set-user-ID dash or BusyBox ash would run the caller's `ENV`, so such a binary must not exist.
> >
> > Follow-up: Which shells treat a set-user-ID bash safely by default?

> [!question] L7: Why does `/opt/homebrew/bin` stop winning over `/usr/bin` inside tmux on macOS, and what are two fixes?
>
> The terminal that launched tmux has the right order.
>
> > [!success]- Answer
> > tmux with an empty `default-command` starts a login shell in every pane, and Apple's `/etc/zprofile` and `/etc/profile` run `path_helper -s`, which rebuilds `PATH` with `/etc/paths` entries first and the inherited entries after them.
> > The inherited user entries therefore move behind the system ones, which is what the measured `path_helper` run showed with `/custom/bin` ending last.
> > One fix is to set `PATH` in `~/.zprofile`, which runs after `/etc/zprofile`; the other is to set tmux `default-command` to a non-login shell so `path_helper` does not run.
> >
> > Follow-up: How do you check what `path_helper -s` does to a given `PATH` without editing any file?

## Related

Prerequisites: [[Environment-Variables-and-Inheritance]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[Sessions-Process-Groups-and-Controlling-Terminals]]

Next: [[PATH-Management-and-path_helper]]

See also: [[Bash-Startup-Files-and-Modes]], [[Zsh-Startup-Files]], [[BASH_ENV-and-ENV]], [[Bash-POSIX-Mode]], [[Zsh-Emulation-Modes]], [[Dash-and-Bashisms]], [[BusyBox-ash]], [[mksh]], [[ksh93-Features]], [[Strict-POSIX-Shells-posh-and-yash]], [[SSH-Remote-Command-Quoting]], [[GitHub-Actions-Shells-and-Flags]], [[Init-Systems-SysV-and-systemd]], [[Prompt-Design-and-Performance]], [[Dotfiles-Managers]], [[Nix-home-manager]], [[direnv]]

## Further reading

- POSIX.1-2024, XCU `sh`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html - the definition of interactive shells and of `ENV`, and the absence of any login-shell concept.
- POSIX.1-2024, XCU 2.5.3 Shell Variables, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the normative `ENV` text, including the real-versus-effective ID rule.
- bash-5.3 `shell.c` and `doc/bashref.texi`, https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz - `run_startup_files()` and the manual's Bash Startup Files section.
- zsh manual, Files and Invocation, https://zsh.sourceforge.io/Doc/Release/Files.html - the authoritative order of the five files and the `RCS`, `GLOBAL_RCS`, and `ZDOTDIR` rules.
- zsh `Src/init.c`, https://raw.githubusercontent.com/zsh-users/zsh/master/Src/init.c - `run_init_scripts()` and `sourcehome()`, including the separate sh and ksh emulation branch.
- dash `src/main.c` and `src/options.c`, https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c - the whole sh-family startup in under 100 lines.
- BusyBox `shell/ash.c`, https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c - the same shape in `ash_main()`.
- mksh `main.c` and `mksh.1`, https://raw.githubusercontent.com/MirBSD/mksh/master/main.c - the `${ENV:-~/.mkshrc}` default and the privileged-shell rule.
- ksh93 `sh/main.c`, `sh/init.c`, and `sh.1`, https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/main.c - the `rc` option, the `$HOME/.kshrc` default, and `/etc/ksh.kshrc`.
- yash `yash.c` and invocation documentation, https://magicant.github.io/yash/doc/invoke.html - XDG-aware startup files and the statement that yash never reads `~/.profile`.
- posh `main.c`, https://salsa.debian.org/clint/posh/-/raw/master/main.c - why a strict policy shell reads no `ENV`.
- OpenSSH `session.c` and sshd(8), https://raw.githubusercontent.com/openssh/openssh-portable/master/session.c - how sshd builds `argv` for a login shell and for a command.
- util-linux `login.c` and `su-common.c`, https://raw.githubusercontent.com/util-linux/util-linux/master/login-utils/login.c - how the hyphen convention is produced.
- sudo manual, https://www.sudo.ws/docs/man/sudo.man/ - the exact wording of `-i` and `-s`.
- tmux manual, https://raw.githubusercontent.com/tmux/tmux/master/tmux.1 - `default-command` and `default-shell`.
- crontab(5), https://man7.org/linux/man-pages/man5/crontab.5.html - the environment cron gives a job.
- systemd `environment.d(5)` and `pam_env(8)`, https://raw.githubusercontent.com/systemd/systemd/main/man/environment.d.xml - where session variables belong when no shell is involved.
- GitHub Actions workflow syntax, https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax - the hermetic `bash --noprofile --norc` invocation.
- Apple `zprofile` in apple-oss-distributions/zsh, https://raw.githubusercontent.com/apple-oss-distributions/zsh/main/zprofile - the `path_helper` call in every macOS zsh login shell.
- CVE-2014-6271, https://cveawg.mitre.org/api/cve/CVE-2014-6271 - environment-variable code execution in bash before any startup file runs.
