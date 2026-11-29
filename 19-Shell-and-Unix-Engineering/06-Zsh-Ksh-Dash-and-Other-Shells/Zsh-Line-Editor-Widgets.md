---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://zsh.sourceforge.io/Doc/Release/Zsh-Line-Editor.html"
  - "https://zsh.sourceforge.io/Doc/Release/Zsh-Modules.html"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_main.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_thingy.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_keymap.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_params.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_utils.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_vi.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_hist.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle.mdd"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/params.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/init.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/NEWS"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://magicant.github.io/yash/doc/_bindkey.html"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh.1"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/mkbltnmlst.sh"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/zle_keymap.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9.2/Src/Zle/zle_keymap.c"
  - "https://tiswww.case.edu/php/chet/bash/CHANGES"
---

# Zsh Line Editor Widgets

> [!summary] Claim
> A ZLE widget is a name (a "thingy") that resolves to either a C function or a shell function, run by the editor's read loop with the edit buffer exposed as local special parameters, so every key binding in an interactive zsh is a keymap lookup, a name resolution, a call, and a redisplay.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

Mechanism: `zlecore()` loops "read a key sequence with `getkeycmd()`, resolve the bound name, run `execzlefunc()`, run the undo and redraw bookkeeping, repaint"; a widget made with `zle -N name function` runs that function with `stdin` on `/dev/null` and `BUFFER`, `CURSOR`, `LBUFFER`, `RBUFFER`, `KEYS`, `WIDGET`, `NUMERIC` as function-local specials (`Src/Zle/zle_main.c`, `zlecore`, `execzlefunc`; the lab asserts the effects).
Rule: wrap, never replace blindly: call builtins through their immortal dotted names (`zle .accept-line`), compose hooks with `add-zle-hook-widget`, and write only to `BUFFER`, `LBUFFER`, `RBUFFER`, `CURSOR`, `region_highlight`, `POSTDISPLAY` from inside a widget.
Trap: names that look obvious are wrong: `KEYMAP` is `main`, not `viins`, after `vi-insert`; a binding whose last key is `^D` is end-of-file on an empty line before the widget is even looked up; `zle-line-init` leaves `LASTWIDGET` set to `zle-line-init` (each is asserted by the lab).
Portability fact: POSIX specifies only `set -o vi` (POSIX.1-2024 XCU sh, Command Line Editing); `zle`, `bindkey` and `vared` exist only in zsh, and a zsh started as `zsh --emulate sh` does not even autoload them until `zmodload zsh/zle` (lab, zsh 5.9.2 and 5.9).
When not to use it: logic that must also run in bash, in a script, or on a CI box belongs in a separate program that the widget merely calls; do not fork per keystroke, and do not put a widget on a path that needs a different shell's editor (`bind -x` in bash, a `KEYBD` trap in ksh93).

## Mental model

```mermaid
flowchart LR
  T["terminal bytes<br/>raw mode"] --> K["getkeymapcmd<br/>keymap lookup<br/>KEYTIMEOUT on a bound prefix"]
  K -->|"bindkey -s string<br/>at most 20 hops"| P["pushed back<br/>as input"]
  P --> K
  K --> TH["thingy<br/>name -> widget<br/>refcounted hash table"]
  TH --> W{"widget kind"}
  W -->|"builtin"| C["C function<br/>self-insert, accept-line"]
  W -->|"zle -N"| F["shell function<br/>stdin /dev/null<br/>BUFFER CURSOR as locals"]
  F -->|"zle .name"| C
  C --> B["handleundo<br/>zle-line-pre-redraw"]
  F --> B
  B --> R["zrefresh<br/>skipped while typeahead is queued"]
  R --> T
  FD["zle -F handlers"] -.->|"ready fd while waiting for a key"| K
  H["zle-line-init<br/>zle-line-finish<br/>zle-keymap-select"] -.->|"zlecallhook"| F
```

The editor reads bytes from the terminal and `getkeymapcmd` accumulates them until the sequence is a complete binding that is not also a prefix of a longer one, waiting `KEYTIMEOUT` only when a shorter binding already exists.
A binding is either a widget name or, for `bindkey -s`, a string that is pushed back as input and read again, at most twenty times in a row.
The name resolves through the thingy table to a widget, which is a C function for the standard widgets and a shell function for ones made with `zle -N`; a shell function can call back into builtins through `zle`.
After every widget the editor records an undo entry, runs the `zle-line-pre-redraw` hook, and repaints unless more input is already queued.
File descriptors registered with `zle -F` are polled while the editor waits for a key, and the lifecycle hooks are ordinary widgets looked up by fixed names.

## How it works

### Where the editor lives

ZLE is the module `zsh/zle`, and its builtins `bindkey`, `vared` and `zle` are autoloaded features (`autofeatures="b:bindkey b:vared b:zle"` in `Src/Zle/zle.mdd`, zsh master).
The editor is used only when the `ZLE` option is on and the shell reads from a terminal (zshzle 18.1); `zleread()` in `zle_main.c` is the entry point, called once per line for `PS1`, `PS2`, `PS3` and `vared`.
`CONTEXT` reports which one: `start`, `cont`, `select` or `vared` (zshzle 18.5).
ZLE does not recurse: if `zleread()` is entered while the editor is active (a `select` loop inside a widget), it prints the prompt to file descriptor 2 and reads with the plain `shingetline()` instead (`zle_main.c`, `zleread`).

A zsh started as `zsh --emulate sh` (or `ksh`, or `csh`) does not register the autoloaded builtins: `whence -w zle` prints `none`, and `zle -l` fails with `command not found: zle` (hand run and lab, zsh 5.9.2 and macOS `/bin/zsh` 5.9).
`emulate sh -c 'zle -l'` inside a native zsh still works, and an explicit `zmodload zsh/zle` registers the builtins under `--emulate sh` (lab).
The skip is generated at build time: `Src/mkbltnmlst.sh` wraps the `autofeatures()` registration of every module that declares only `autofeatures` (no `autofeatures_emu`) in `if (EMULATION(EMULATE_ZSH))`, and `zle.mdd` declares only `autofeatures`, so a shell that starts in another emulation never registers `bindkey`, `vared` or `zle` (`Src/mkbltnmlst.sh`, zsh master, as of 2026-11).

### One iteration of the read loop

`zleread()` expands the prompts, resets `PREDISPLAY` and `POSTDISPLAY`, reads `KEYTIMEOUT` (so a change takes effect at the next line, not mid-line), selects the `main` keymap, pops the buffer stack into the line if `push-line` left one, then sets `zleactive`, paints once, calls the `zle-line-init` hook, and enters `zlecore()` (`zle_main.c`, `zleread`).
The keymap is selected before `zleactive` is set, which is why `zle-keymap-select` does not fire for the initial keymap (`zle_keymap.c`, `selectkeymap`, calls the hook only `if (oname && zleactive && ...)`; the lab asserts no keymap-select line precedes the first transition).

`zlecore()` then repeats, until `done`, an error or a pending exit (`zle_main.c`, `zlecore`):

1. `reselectkeymap()`, and while in `vicmd` with an active region the local keymap `visual` is layered on top.
2. `getkeycmd()` returns the bound thingy.
3. If the line is empty, this is the first line, `IGNOREEOF` is not in effect (`ZLRF_IGNOREEOF`), and the last byte read equals the tty EOF character, the editor sets `eofsent` and leaves the loop; the binding is never executed.
4. `execzlefunc()` runs the widget; a non-zero status calls `handlefeep()`, which beeps.
5. `handleprefixes()`, a vi-mode cursor fix-up, and `handleundo()` close the undo group.
6. `redrawhook()` calls `zle-line-pre-redraw` if it exists.
7. When `BAUD` is set the loop polls the terminal for up to `cost * costmult / 1000` ms, capped at 500, and repaints only if nothing arrived; otherwise it repaints unless input is queued (`kungetct`).

When the loop ends, `zleread()` stores an aborted line in `ZLE_LINE_ABORTED` (or `ZLE_VARED_ABORTED`) and runs the `zle-line-finish` hook only if `done && !exit_pending && !errflag`, so a line abandoned with `^C` never sees that hook (`zle_main.c`, `zleread`; the lab does not exercise `^C`).

### Reading a key sequence

`getkeymapcmd()` appends one input unit at a time to a key buffer and asks `keybind()` for an exact match and `keyisprefix()` whether a longer binding exists, in the local keymap first and then the current one (`zle_keymap.c`, `getkeymapcmd`).
It stops when the sequence is not a prefix of anything.
The timeout is applied from the second read on and only once a binding has matched: a bound prefix that is also the start of a longer binding waits `KEYTIMEOUT` hundredths of a second, and an unbound prefix blocks indefinitely, as the manual says (zshzle 18.2.1).
Widgets flagged `ZLE_VIOPER` (vi operators that wait for a motion) are exempt, because they wait for a key anyway.
If the shorter binding wins, the extra bytes read are pushed back with `ungetbytes()` for the next iteration.
`getkeymapcmd()` also recognises a CSI introducer (`ESC [`) and keeps reading to its final byte within the timeout, discards late terminal query responses, and swallows OSC and DCS strings up to their terminator (`zle_keymap.c`, `getkeymapcmd`, as of zsh master 2026-11; none of this CSI, OSC or DCS handling is in the `zsh-5.9` or `zsh-5.9.2` tags of `zle_keymap.c`, so released 5.9.x shells do not have it).

`bindkey -s in out` binds `in` to a string.
`getkeycmd()` pushes the string back with `ungetbytes_unmeta()` and loops, and the twentieth consecutive string without a real command fails with `string inserting another one too many times`, after which `getkeycmd()` returns `NULL`, and `zlecore()` then sets `errflag` and abandons the current line (`zle_keymap.c`, `getkeycmd`; `zle_main.c`, `zlecore`; the lab asserts the message appears, the line ends empty, and the editor keeps working).

The eight initial keymaps are `emacs`, `viins`, `vicmd`, `viopp`, `visual`, `isearch`, `command` and `.safe`, and one of `emacs` or `viins` is also linked to the name `main` (zshzle 18.2; the lab prints the nine names).
`main` is `viins` when `VISUAL` or `EDITOR` contains the substring `vi` at startup, so `EDITOR=nvim` selects vi mode; the lab asserts `bindkey -lL main` prints `bindkey -A viins main` for `nvim` and `vim`, and `bindkey -A emacs main` for `ed`.
The git master `NEWS` lists under "Changes since 5.9" that the default keymap is now emacs, so this rule is a property of the 5.9 line, not of future releases (`NEWS`, zsh master).

### Thingies, widgets, and the dot names

A key binding stores a name, not a function.
The name is a thingy: a node in a reference-counted hash table (`thingytab`) that either points at a widget or is flagged `DISABLED` because the name is merely referenced (`zle_thingy.c`, header comment).
Several thingies may point at the same widget: each builtin has the canonical name and the dotted name, and `zle -A old new` adds another name for the same widget.
The dotted name is created first and flagged `TH_IMMORTAL`, so it cannot be rebound or deleted (`zle_thingy.c`, `addzlefunction`, `bindwidget`, `unbindwidget`).
That is the mechanism behind the manual's rule that `.name` "can't be rebound" (zshzle 18.4): `zle -N .self-insert f` and `zle -D .self-insert` both fail with ``widget name `.self-insert' is protected`` (lab).
Redefining `self-insert` therefore changes typing, while `zle .self-insert` still runs the builtin (lab).

`zle -N name [function]` allocates a widget whose payload is a function name (default: the widget name), and binds it to the thingy (`zle_thingy.c`, `bin_zle_new`).
The function need not exist when the widget is defined: at call time `execzlefunc()` looks it up in `shfunctab`, and if it is missing the editor shows ``No such shell function `name' `` and falls back to the dotted widget of the same name, if any (`zle_main.c`, `execzlefunc`).
A widget being redefined or deleted while it runs is not freed immediately: `freewidget()` marks it `WIDGET_FREE` when `WIDGET_INUSE` is set, so a widget may redefine itself while it runs, as the manual's `caps-lock` example does from inside `recursive-edit` (`zle_thingy.c`, `freewidget`).
`zle -l` lists user widgets, `zle -l -a` lists all names including builtin and dotted ones (386 names on zsh 5.9.2 and on macOS `/bin/zsh` 5.9, hand run 2026-11-28), and the module `zsh/zleparameter` provides `$widgets` (`builtin`, `user:fn`, or `completion:type:fn`) and `$keymaps` (zsh Modules 22.34; lab).

### Running a shell-function widget

For a shell-function widget `execzlefunc()` does the following (`zle_main.c`, `execzlefunc`):

- Moves the current standard input aside and opens `/dev/null` on file descriptor 0, so a command that reads stdin gets EOF instead of blocking the editor (NEWS, "Changes from 5.3.1 to 5.4.2": previously stdin was closed).
- Calls `startparamscope()` and `makezleparams(0)`, which creates every special parameter as a local at `locallevel + 1` (`PM_SPECIAL|PM_REMOVABLE|PM_LOCAL`); that is why the manual says they "appear as local to any ZLE widget" and why shadowing one needs a nested function with `local -h` (`zle_params.c`, `makezleparams`).
- Sets `sfcontext = SFC_WIDGET` and switches `XTRACE` off for the duration of the call.
- Calls the function through `doshfunc()`; the function name is `$0` and any arguments to `zle name args` are the positional parameters.
- If the function left `errflag` set (a shell error, not just a non-zero status) it clears it and runs the dotted widget of the same name instead, so a broken override of `self-insert` degrades to the builtin (`zle_main.c`, `execzlefunc`, the `execimmortal` call).
- Records the called thingy in `lbindk`, which is what `LASTWIDGET` reports (unless `zle -f nolast` asked to keep the old one), sets `lastcmd`, and resets the widget's flags to zero unless it is re-entered.

Because the widget function runs inside the editor, `read -k` and `read -q` read keys from the terminal even though descriptor 0 is `/dev/null` (zshzle 18.5; lab: `readkey=Z`, and the key never reaches the buffer).
`WIDGET`, `LASTWIDGET`, `KEYS`, `WIDGETFUNC` and `WIDGETSTYLE` describe the invocation: in the lab, a widget bound to `^X2` after typing `a` logs `WIDGET=lab-info LASTWIDGET=self-insert KEYS=^X2 WIDGETFUNC=lab-info WIDGETSTYLE=''`.

### The special parameters

Assigning to the special parameters goes through the setters in `zle_params.c`:

- `BUFFER=x` calls `setline(x, 0)`, which replaces the text and leaves the cursor at its old offset, clamped to the new length (zshzle 18.5; lab: upcasing `abc` with the cursor at 2 leaves `CURSOR=2`).
- `CURSOR=n` clamps `n` into `0..$#BUFFER`; `LBUFFER=x` and `RBUFFER=x` replace one side of the cursor and keep the other.
- `NUMERIC` is unset unless the user gave a numeric argument; `ESC 5` followed by a widget gives `numeric=5`, and the next widget sees it unset (lab).
  Assigning `NUMERIC` sets the numeric argument for builtins called afterwards with `zle`; unsetting it removes the argument (`zle_params.c`, `set_numeric`, `unset_numeric`).
- `PREDISPLAY` and `POSTDISPLAY` add non-editable text before and after the buffer and are reset for each new editor invocation; `region_highlight` takes strings such as `0 3 bold memo=lab` (a `P` prefix includes `PREDISPLAY` in the offsets, and the `memo=` field needs 5.9 because 5.8 and older misparse it, zshzle 18.5).
- `MARK`, `REGION_ACTIVE`, `YANK_START`, `YANK_END`, `HISTNO`, `UNDO_CHANGE_NO`, `UNDO_LIMIT_NO`, `killring`, `CUTBUFFER`, `registers`, `ISEARCHMATCH_*`, `SUFFIX_*` and `ZLE_STATE` expose the rest of the editor state (zshzle 18.5).
- Offsets count characters, in the same units as `CURSOR`; `get_cursor()` converts from the metafied line when needed (`zle_params.c`).

Inside completion widgets and traps that run while the editor is active the same parameters exist read-only (`makezleparams(1)`, zshzle 18.5).

### Calling other widgets and setting flags

`zle name [-n num | -N] [-K keymap] [-w] [-f nolast] [--] args` runs a widget by name (`zle_thingy.c`, `bin_zle_call`).
It fails with `widgets can only be called when ZLE is active` outside the editor and `zle` with no arguments returns 1 there (lab, asserted for zsh).
`-n` and `-N` save and restore the numeric argument, `-K` selects a keymap for the call, `-w` makes `WIDGET` and friends describe the called widget (otherwise they keep describing the outer one), and `-f nolast` leaves `LASTWIDGET` unchanged.
A non-zero status from a widget called through `zle` does not beep; the same status returned from the outer widget does (lab: `bell=1` for a widget that returns 1, `bell=0` and `inner-status=1` when it is called with `zle`).

`zle -f flag...` sets flags on the running widget and is valid only inside one (`zle_thingy.c`, `bin_zle_flags`):

- `yank` and `yankbefore` mark that text was yanked, `kill` makes consecutive kills append to the cut buffer, and `vichange` makes the widget repeatable with `vi-repeat-change`.
- The source handles exactly these four; the `menucmp`, `linemove` and `keepsuffix` flags are present only in a comment saying they would have no effect for user widgets.
- Flags live on the widget for one invocation: `execzlefunc()` sets `w->flags = 0` after the function returns.

`zle -U string` pushes the string onto the input stack, last pushed processed first, and the characters of one string in order (`zle_thingy.c`, `bin_zle_unget` pushes from the end of the string); it has no effect on `BUFFER` until the widget returns (lab: pushing `bbb` then `aaa` gives `aaabbb`, with `BUFFER` empty inside the widget).
The pushed characters are processed as typed keys, including any binding they trigger.

### Hooks and special widgets

`zlecallhook(name, arg)` looks up a thingy by name and, if a widget exists, runs it with one argument (`zle_utils.c`, `zlecallhook`).
The names are fixed: `zle-line-init`, `zle-line-finish`, `zle-keymap-select` (receives the previous keymap as `$1`), `zle-line-pre-redraw`, `zle-history-line-set`, `zle-isearch-update` and `zle-isearch-exit` (zshzle 18.5.1; `zle_main.c`, `zle_keymap.c`, `zle_hist.c`).
Only one widget can have each name, so a second `zle -N zle-line-init` replaces the first; the contributed function `add-zle-hook-widget` keeps a list and calls each in order (shipped in the zsh function directory, seen in the 5.9.2 install here; its header comment says an existing hook widget is preserved and called first).
`zlecallhook` runs the hook as an ordinary widget, so afterwards `LASTWIDGET` names the hook (lab: the first widget after startup sees `LASTWIDGET=zle-line-init`).
`redrawhook()` duplicates that logic but saves and restores `lbindk`, `bindk` and `lastcmd`, so `zle-line-pre-redraw` does not disturb `LASTWIDGET` (`zle_main.c`, `redrawhook`).

In vi mode, `vi-insert` and `vi-cmd-mode` select keymaps by name: entering command mode selects `vicmd`, and returning to insert selects `main`, so `KEYMAP` is `main` again, never `viins`, unless the user bound something else (`zle_vi.c`, `startvitext`, `vicmdmode`; lab: `keymap-select new=vicmd old=main`, then `new=main old=vicmd`).
`vicmdmode()` also calls `mergeundo()`, which is why one `u` in command mode undoes a whole insert session.

### Asynchronous input and output

`zle -F [-w] fd handler` registers a handler.
While the editor waits for the terminal, `raw_getbyte()` polls the terminal and every registered descriptor, serves the terminal first (if the terminal is ready it returns to read the key without calling any handler), and otherwise calls the handlers for ready descriptors (`zle_main.c`, `raw_getbyte`).
A plain handler is a function called with the fd, plus `hup`, `nval` or `err` if the poll reported it; with `-w` the handler is a widget run through `zlecallhook` with the fd as `$1`, so it can edit `BUFFER`, but the display does not change until `zle -R` or the next redraw (zshzle 18.3; lab: a `-w` handler sets `BUFFER` to the line read from a FIFO, a plain handler logs the fd it was given).
A handler that leaves an error flag set has it cleared; the remaining handlers of that round still run, but `errtry` stops any handler from running again for the rest of that wait for a key (`zle_main.c`, `raw_getbyte`: "No sensible way of handling errors here").
A handler that does not drain its descriptor is called again immediately, so the terminal can become unusable (zshzle 18.3).

Output from anything that runs while the editor is waiting (a trap, a plain `zle -F` handler) must call `zle -I` first, which invalidates the display so the editor repaints after the output; `zle -R string` and `zle -M string` show a message below the line; `reset-prompt` re-expands the prompts and redraws (zshzle 18.3, 18.6.6).
The lab sends `SIGUSR1` to an idle editor and a `TRAPUSR1` calls `zle -I` with status 0.

### Undo, errors, and beeps

`handleundo()` runs after every widget and records one undo entry for everything the widget changed, however many assignments it made (`zle_main.c`, `zlecore`; `zle_utils.c`, `handleundo`).
`zle split-undo` inserts a boundary: two assignments in one widget revert together with one `undo`, and with a `split-undo` between them only the second reverts (lab: `abc` then a widget that appends `X` and `Y`, one `^_`, gives `abc` or `abcX`).
A widget that returns non-zero makes the editor beep unless `BEEP` is unset; this is `handlefeep()` in `zlecore`, and `bin_zle_call` does not call it (lab).

### Redisplay, highlighting, and paste

Highlighting comes from `zle_highlight` (contexts `region`, `isearch`, `suffix`, `paste`, `special`, `default`) and from `region_highlight`, with the application order given in zshzle 18.7: region-like contexts first, then `region_highlight`, then the other contexts, last writer wins.
The lab's `highlight` scenario sets `region_highlight=("0 3 bold memo=lab")` and the terminal output then contains `ESC [ 1 m`, which the plain scenario never emits.
Bracketed paste is on by default: `zle_bracketed_paste` is the array `(ESC[?2004h ESC[?2004l)` that the editor writes before and after reading a line, and the `bracketed-paste` widget is bound to `ESC[200~` in the emacs, vicmd and viins keymaps (zshzle 18.6.6; `zle_main.c`; NEWS 5.1 added it, and 5.2 made paste highlighting default).
The raw pty output of every lab scenario contains `ESC[?2004h` once the editor starts and `ESC[?2004l` when a line ends.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| `KEYTIMEOUT` default | 40 hundredths of a second, so 0.4 s | zshzle 18.2.1; `Src/params.c` (`setiparam("KEYTIMEOUT", 40)`), zsh master, as of 2026-11 |
| `KEYTIMEOUT` unit and clamp | hundredths of a second, clamped to `ZMAXTIMEOUT * 100`, with `ZMAXTIMEOUT = 1 << (sizeof(int)*8 - 11)` = 2097152 s (about 24.3 days) for a 32-bit `int` | `zle_main.c`, `calc_timeout` |
| Prefix wait measured, `KEYTIMEOUT=100` | `elapsed_ms=1008.8` in one run; the lab asserts at least 900 | lab `keytimeout-long`, zsh 5.9.2, macOS arm64, 2026-11-28 |
| Same keys typed as the longer sequence | `elapsed_ms=0.1` in one run; the lab asserts under 900 | lab `keytimeout-fast`, same host |
| `bindkey -s` replacement chain | 20 strings without a real command, then `string inserting another one too many times` | zshzle 18.2.1; `zle_keymap.c`, `getkeycmd` (`++hops == 20`); lab `macro-loop` |
| Initial keymaps | 8 (`emacs`, `viins`, `vicmd`, `viopp`, `visual`, `isearch`, `command`, `.safe`) plus the name `main` | zshzle 18.2; lab prints the nine names |
| Widget names from `zle -l -a` | 386 on zsh 5.9.2 and on macOS `/bin/zsh` 5.9 (includes the dotted duplicates); the lab asserts at least 300 | hand run and lab, 2026-11-28 |
| Kill ring default size | 8 | zshzle 18.5 (`killring`) |
| vi register buffers | 37 (26 named, `"0`, `"1` to `"9`, `"_`) | zshzle 18.6.6 (`vi-set-buffer`) |
| Standard input of a widget function | 0 bytes, not a tty | lab `stdin`; NEWS, "Changes from 5.3.1 to 5.4.2" |
| Redraw deferral when `BAUD` is set | at most 500 ms of polling before a repaint | `zle_main.c`, `zlecore` (`if (to > 500) to = 500`) |
| `zle` outside the editor | status 1; `zle name` status 1 with `widgets can only be called when ZLE is active` | lab `outside-zle.sh`, zsh |
| `zle-line-pre-redraw` after typing in the lab | ran at least once (`redraws-positive=1`); `zlecore` calls it after every widget | lab `hooks`; `zle_main.c`, `zlecore` |

I did not measure the per-keystroke cost of a widget; any such figure should come from `zprof` or `EPOCHREALTIME` around the call on the machine in question.

## Portability

| Shell | Bind a key | Run shell code from a key | Edit buffer from that code | Evidence |
|---|---|---|---|---|
| POSIX sh | none; only `set -o vi` | none | none | POSIX.1-2024 XCU sh, Command Line Editing |
| macOS bash 3.2.57 | `bind` (present) | `bind -x` runs the command | `READLINE_LINE` and `READLINE_POINT` were empty in a hand probe (`RL=[] P=[]`); the 3.2 manual does not mention them, and they arrived in bash 4.0 | lab `presence.sh`; hand probe on the host, 2026-11-28; macOS `bash.1`; bash `CHANGES`, bash-4.0-alpha item bb |
| current bash (5.3) | `bind` | `bind -x` | `READLINE_LINE`, `READLINE_POINT`, `READLINE_MARK` (bash 5.1), `READLINE_ARGUMENT` (bash 5.2); changes are reflected | bash 5.3 man page, `bind -x`; bash `CHANGES` (5.1-alpha, 5.2-alpha); hand probe `RL=[abc] P=[3]` |
| zsh native | `bindkey`, `zle`, `vared` | any shell function through `zle -N` | `BUFFER`, `LBUFFER`, `RBUFFER`, `CURSOR` and the rest, read-write in a widget | lab `presence.sh`, `outside-zle.sh` and every interactive scenario |
| zsh `--emulate sh` | `zle`, `bindkey`, `vared` absent until `zmodload zsh/zle` | same as native after the `zmodload` | same | lab `presence.sh` and the emulate test |
| dash | none | none | none | lab `presence.sh` (`bind=no`, `bindkey=no`) |
| ksh93 (93u+ 2012, 93u+m) | no `bind`; `KEYBD` trap | `KEYBD` trap fires after each key or `ESC` sequence | `.sh.edchar` (replaceable), `.sh.edcol`, `.sh.edmode`, `.sh.edtext` | `sh.1` "Key Bindings" in ksh93u+m; lab `presence.sh` run on 93u+ 2012 |
| mksh | `bind` binds editing commands and macros | no | no | `mksh.1` `bind`; lab `presence.sh` expects `bind=yes` |
| yash | `bindkey` for a fixed set of line-editing commands; not available in the POSIXly-correct mode | no | no | yash manual, Bindkey built-in; lab `presence.sh` expects `bindkey=yes` |
| posh | none | none | none | lab `presence.sh` run on posh 0.14.1 (Debian), all `no`, 2026-11-29 |
| BusyBox ash | none | none | none | lab `presence.sh` run on BusyBox 1.37.0 (Alpine and Debian), all `no`, 2026-11-29 |
| GNU, BSD and macOS, BusyBox, uutils utilities | not involved | not involved | not involved | the lab calls only `cat`, `wc`, `sort`, `tr`, `sed` and `mktemp` for plain output |

I ran `presence.sh` and `outside-zle.sh` under zsh, `zsh --emulate sh`, dash, bash 5.3, bash 3.2.57 and ksh93u+ 2012 (`/bin/ksh`) on the host, and `presence.sh` once each under posh 0.14.1 and BusyBox 1.37.0 `ash` in the Debian and Alpine containers; the mksh row comes from its manual and from the lab's assertion.
The yash row is confirmed by its manual ("It cannot be used in the POSIXly-correct mode") and the ksh93 row by `sh.1` (`KEYBD`, `.sh.edchar`, `.sh.edcol`, `.sh.edmode`, `.sh.edtext`).
Within zsh: `zle -F` needs `poll` or `select`, widget-based `zle -F -w` is listed in NEWS under "Changes from 5.0.0 to 5.0.8" ("the handler for such file descriptors can be a line editor widget"), `region_highlight` `memo=` needs 5.9.

## Worked example

The [lab](../labs/06-zsh-line-editor-widgets/) drives an interactive `zsh -i` on a pseudo-terminal through `zsh/zpty`, types keys at it, and reads a log that the widgets write; the display itself is never parsed, except for two escape-sequence checks (bold and bell).
`zle-drive.sh SCENARIO` finds `zsh`, `zle-session.zsh` makes the pty and the private `ZDOTDIR`, and `widgets.zsh` is sourced by the editor under test.

Simplified excerpt of `widgets.zsh` (the upcase, info, two-edit and push widgets, with their bindings in `emacs`, `viins` and `vicmd`):

```zsh
lab-bind() {
  local km
  for km in emacs viins vicmd; do
    bindkey -M "$km" "$1" "$2"
  done
}

lab-dump() {
  lab-log "END BUFFER=${(qq)BUFFER} CURSOR=$CURSOR LBUFFER=${(qq)LBUFFER} RBUFFER=${(qq)RBUFFER} KEYMAP=$KEYMAP"
}
zle -N lab-dump
lab-bind '^XD' lab-dump

lab-upcase() {
  BUFFER=${(U)BUFFER}
}
zle -N lab-upcase
lab-bind '^X1' lab-upcase

lab-push() {
  local before=$BUFFER
  zle -U bbb
  zle -U aaa
  lab-log "push inside=${(qq)BUFFER} before=${(qq)before}"
}
zle -N lab-push
lab-bind '^X5' lab-push
```

Running three scenarios (the `T` values in timing lines are elided; captured on macOS arm64, zsh 5.9.2, 2026-11-28):

```text
$ ZLE_LAB_TMP=$PWD/tmp ./zle-drive.sh buffer
END BUFFER='hello world' CURSOR=6 LBUFFER='hello ' RBUFFER='world' KEYMAP=main
raw bold=0 loop-error=0 bell=0
$ ZLE_LAB_TMP=$PWD/tmp ./zle-drive.sh push
push inside='' before=''
END BUFFER='aaabbb' CURSOR=6 LBUFFER='aaabbb' RBUFFER='' KEYMAP=main
raw bold=0 loop-error=0 bell=0
$ ZLE_LAB_TMP=$PWD/tmp ./zle-drive.sh hooks
init KEYMAP=main
keymap-select new=vicmd old=main
keymap-select new=main old=vicmd
redraws-positive=1
END BUFFER='x' CURSOR=1 LBUFFER='x' RBUFFER='' KEYMAP=main
raw bold=0 loop-error=0 bell=0
```

The `buffer` scenario types `hello world`, sends five `^B`, then `^XD`; `hooks` runs under `bindkey -v` with `KEYTIMEOUT=10` and types `ESC`, `i`, `x`.
The timing pair shows the cost of a bound prefix: `^Xp` alone waits for `KEYTIMEOUT=100` (`elapsed_ms=1008.8`), while `^Xpq` typed at once runs the long binding with `elapsed_ms=0.1`.
Under `LAB_SHELL=zsh` the suite `zle.bats` printed `ok` for all 28 tests, and under `LAB_SHELL="zsh --emulate sh"` it printed `ok` for all 28 as well (both runs on the host, 2026-11-28); the other shells run the same file through the matrix.

## Pitfalls

> [!warning] A binding that ends in `^D` is end-of-file on an empty line
> Trigger: `bindkey '^X^D' my-widget` and the key sequence typed at an empty prompt.
> Symptom: the shell exits; the widget never runs (lab: `inner-shell-exited=yes`, and with `x` in the buffer the same keys log `END eofdump BUFFER='x'`).
> Cause: `zlecore` compares the last byte with the tty EOF character before it executes the binding (`zle_main.c`, `zlecore`).
> Fix: end multi-key bindings in a key other than the `stty eof` character, or check `stty -a` and rebind.

> [!warning] Testing `KEYMAP` for `viins`
> Trigger: a prompt indicator written as `case $KEYMAP in viins) ... ;; vicmd) ... ;; esac` in `zle-keymap-select`.
> Symptom: after `ESC` then `i` the indicator stays on the command-mode text, because `KEYMAP` is `main` again; the hook also never runs for the first keymap.
> Fix: treat `vicmd` as the special case and anything else as insert, and set the initial indicator in `zle-line-init` (lab: `keymap-select new=main old=vicmd`).

> [!warning] Replacing a builtin widget and then calling it by its plain name
> Trigger: `zle -N accept-line my-accept` and `my-accept` calling `zle accept-line`.
> Symptom: the call resolves to your own widget again, since the name now points at it; this is the case the dotted names exist for.
> Fix: call `zle .accept-line`, or save the original first with `zle -A accept-line orig-accept-line` (both names then share the builtin widget).
> The lab shows `.self-insert` inserting `i` while `self-insert` is replaced by an upcasing widget.

> [!warning] Assuming stdin works in a widget
> Trigger: `read line` or a command that reads stdin inside a widget.
> Symptom: immediate EOF, an empty variable, no prompt; `fzf`-style tools see no tty.
> Fix: read keys with `read -k` (lab: `readkey=Z`), run interactive programs with `</dev/tty`, and call `zle reset-prompt` or `zle -I` before and after as appropriate.
> The lab shows `stdin tty=no bytes=0`.

> [!warning] Printing from a widget, trap or handler without telling the editor
> Trigger: `print`, `echo` or an external command writing to the terminal while the editor owns the screen.
> Symptom: output lands in the middle of the edit line and the next repaint overwrites it or leaves it garbled.
> Fix: use `zle -M` for a message, `zle -I` before output from a trap or a plain `zle -F` handler (lab: `trap zle-I status=0`), and `zle -R` after changing `region_highlight` or the display outside a returning widget.

> [!warning] Overwriting a hook another plugin installed
> Trigger: two files each run `zle -N zle-line-init their-function`.
> Symptom: only the last survives, with no warning, because the hook is a single name (`zle_utils.c`, `zlecallhook`).
> Fix: `autoload -Uz add-zle-hook-widget` and `add-zle-hook-widget line-init my-widget`; it preserves an existing hook widget and calls it first (header of the shipped function).

> [!warning] Reading `LASTWIDGET` right after the editor starts
> Trigger: a widget that tests `LASTWIDGET` for `self-insert`, `up-line-or-history` and so on, when `zle-line-init` is defined.
> Symptom: the first key after a prompt sees `LASTWIDGET=zle-line-init`, because `zlecallhook` runs the hook as an ordinary widget (lab `info-first`).
> Fix: do not key behavior on the predecessor of the first key; `zle-line-pre-redraw` saves and restores `LASTWIDGET` and does not have this effect.

> [!warning] `KEYTIMEOUT` shortened until `ESC` sequences break
> Trigger: `KEYTIMEOUT=1` in vi mode to remove the delay after `ESC`, then arrow keys or `Alt` combinations over a slow link.
> Symptom: `ESC` fires `vi-cmd-mode` before the rest of the sequence arrives and the remaining bytes are typed as vi commands.
> Mechanism: the wait applies only because `ESC` is a bound prefix and ends after `KEYTIMEOUT` hundredths of a second (`getkeymapcmd`); the failure mode follows from that and I did not measure it over a real network.
> Fix: pick the smallest value that survives the slowest link you use, or unbind the long `ESC` sequences you never use with `bindkey -rpM viins '^['` (manual example, 18.3), which removes the prefix and so the wait.

> [!warning] `zle-line-finish` does not run for an aborted line
> Trigger: relying on the hook to restore terminal state (cursor shape, application mode) after every line.
> Symptom: after `^C` at the prompt the state stays changed until the next successful line.
> Cause: `zleread()` calls the hook only `if (done && !exit_pending && !errflag)`.
> Fix: also restore state in `precmd` or after the editor returns, since that runs for aborted lines too (derived from the source; the lab does not send `^C`).

> [!warning] `zsh --emulate sh` has no `zle`
> Trigger: a script with `#!/bin/sh` that is really zsh in `sh` emulation calling `bindkey` or `zle -N`.
> Symptom: `command not found: zle` with status 127 (lab, zsh 5.9.2 and 5.9).
> Fix: `zmodload zsh/zle` first, or keep editor configuration in a native zsh startup file ([[Zsh-Startup-Files]]).

## Security and robustness

- A widget is code that runs on every key it is bound to, with the user's privileges, and a sourced plugin that rebinds `accept-line` sees and can rewrite every command line before it runs, because `accept-line` is resolved by name at each Enter.
  Treat editor plugins like shell startup files: pin, review, and prefer wrappers that call `zle .accept-line`.
- `zle -U string` is processed as typed keys, including `^M` (accept-line) and any `bindkey -s` macro; pushing untrusted text without neutralizing control characters can execute a command (by the documented semantics; the lab pushes only letters).
- Bracketed paste keeps pasted newlines from accepting a line, and the highlighted paste shows what was inserted (NEWS 5.1, 5.2), but control characters pasted into the buffer are still part of it; they are displayed as `^[` and so on (zshzle 18.7), and the terminal emulator must filter the end marker for the protection to hold ([[Readline-and-inputrc]], [[Terminal-Escape-Injection]]).
- Do not interpolate buffer text into a prompt with double quotes when `PROMPT_SUBST` is on: the text is expanded again at display time.
  Hand run, zsh 5.9.2: `setopt prompt_subst; v='$(echo INJECTED >&2)'; PS1="x${v}"; print -P -- "$PS1"` printed `INJECTED`, while `PS1='x${v}'` printed the text `x$(echo INJECTED >&2)` literally and ran nothing, because the second form stores the reference and not the text (re-run by the verifier, zsh 5.9.2, 2026-11-28).
  `reset-prompt` re-expands the prompts, so a widget that sets `PS1` from `BUFFER` re-runs this on every keystroke.
- Widget code should run in bounded time: it blocks the editor, and with `zle -F` a handler that never consumes its descriptor is invoked in a tight loop (zshzle 18.3); give external commands a timeout, and keep per-keystroke work independent of the buffer size where possible.
- Removing an `zle -F` handler from inside a signal trap "may cause unpredictable behavior" (zshzle 18.3).
- Errors are contained: a shell error in a widget function triggers the dotted fallback instead of leaving the editor wedged, and a failing widget only beeps; but `zle -F` handler errors are cleared without a message (`zle_main.c`).

## The principal's view

The decision is what belongs in the editor and what only touches it.
A widget is the right tool for editing-time ergonomics that need the live buffer: expand an abbreviation on space, reformat on `accept-line`, show a mode indicator, bind a key to launch a picker that returns text.
It is the wrong place for anything that must also work in a script, in bash on the CI box, or over a dumb terminal, and zsh's widgets are not portable to any other shell: the nearest equivalents are `bind -x` with `READLINE_LINE` (bash 4.0 and later, per bash `CHANGES`; bash 3.2.57 ran the command but exposed an empty buffer in my probe), a `KEYBD` trap in ksh93, and fish's own `bind` ([[Fish]]).

The trade-off is cost against power: a widget runs in the editor's thread, blocks every keystroke behind it, and costs a function call plus whatever it forks; syntax highlighting through `zle-line-pre-redraw` runs after every widget, which is why the common design is a small widget that calls a fast external program and applies its answer.
Prefer that shape for anything beyond a few lines: the program holds the logic and is testable without a terminal, and each shell gets a thin adapter that feeds it the buffer and installs the result (zsh: assign `BUFFER`; bash: assign `READLINE_LINE`).
Keep zsh-specific machinery small and compositional: use `add-zle-hook-widget` rather than the raw hook names, wrap with `zle .name`, keep widget names namespaced, save an old widget with `zle -A` before replacing it, and run the lab-style pty test for every widget that matters, because the display cannot be unit-tested any other way.

Use a different tool when the user needs the same behavior across shells (a standalone TUI that prints a result on stdout), when the behavior is policy rather than editing (a wrapper script or a command-line check belongs outside the editor), or when the work is heavy enough to want a compiled language.
Do not use zsh-specific editing in an image's `/bin/sh`: if the sh is dash or BusyBox ash, `zle` and `bindkey` do not exist ([[Choosing-a-Shell]], [[Zsh-Emulation-Modes]]).

## Interview questions

> [!question] L5: What is the difference between `zle -N lab-upcase` and `bindkey '^X1' lab-upcase`, and what must be true for the key to work?
>
> > [!success]- Answer
> > `zle -N name [function]` creates a widget: a thingy named `name` that points at a shell function, by default the function of the same name.
> > `bindkey keys name` only stores the name in a keymap; nothing checks that the name is a widget when it is bound.
> > At the keypress the editor resolves the name through the thingy table; if no widget exists it reports that there is no such widget, and if the widget's function does not exist it reports `No such shell function`.
> > Both steps are needed, and the binding must be in the keymap that is current (`main` links to `emacs` or `viins`; `vicmd` needs its own).
> >
> > Follow-up: What does `bindkey -M vicmd` change, and how do you bind one widget in all three main keymaps?

> [!question] L5: Predict the output when, in the emacs keymap, the user types `abc`, presses `^B` once, then the key bound to `lab-upcase` (`BUFFER=${(U)BUFFER}`), then a key bound to a dump widget that logs `BUFFER`, `CURSOR`, `LBUFFER`, `RBUFFER`.
>
> > [!success]- Answer
> > The log line is `END BUFFER='ABC' CURSOR=2 LBUFFER='AB' RBUFFER='C' KEYMAP=main`.
> > Assigning `BUFFER` replaces the text and keeps the cursor at its old offset, clamped to the new length, and the offset was 2 after `^B`.
> > The lab's `upcase` scenario prints exactly this line.
> >
> > Follow-up: What would `CURSOR` be if the widget assigned `LBUFFER=${(U)LBUFFER}` instead, and what is the new `RBUFFER`?

> [!question] L5: Why does `read -r line` inside a widget return immediately with an empty variable, and what do you use instead?
>
> > [!success]- Answer
> > The editor opens `/dev/null` on descriptor 0 for widget functions so a stray command cannot block the editor by reading the terminal.
> > `read` therefore gets EOF at once (the lab logs `stdin tty=no bytes=0`).
> > `read -k` and `read -q` read keys from the terminal itself and work (`readkey=Z` in the lab); for a whole line use `vared` or a recursive edit, or run the interactive program with `</dev/tty` and repaint with `zle reset-prompt` afterwards.
> >
> > Follow-up: Why was descriptor 0 closed before zsh 5.4.2 and redirected afterwards, and what broke with a closed descriptor?

> [!question] L6: Debug this script, whose prompt shows `[N]` after `ESC` but never goes back to `[I]` after `i` and starts with no indicator at all:
> ```zsh
> function zle-keymap-select {
>   case $KEYMAP in
>     vicmd) MODE='[N]' ;;
>     viins) MODE='[I]' ;;
>   esac
>   zle reset-prompt
> }
> zle -N zle-keymap-select
> ```
>
> > [!success]- Answer
> > After `vi-insert` the editor selects the keymap named `main`, so `KEYMAP` is `main` and the `viins` arm never matches; the lab logs `keymap-select new=main old=vicmd`.
> > The hook also does not run for the keymap selected when the line starts, because that selection happens before the editor is marked active, so no indicator is set until the first change.
> > Fix: make `vicmd` the special case with `*)` for insert, and define a `zle-line-init` widget that sets the initial indicator and calls `zle reset-prompt`; install both with `add-zle-hook-widget` so another plugin's hook is not lost.
> >
> > Follow-up: Why does `reset-prompt` appear in the hook, and what stops it from looping?

> [!question] L6: Why is there a visible delay after `ESC` in vi mode, how long is it by default, and how do you remove it without breaking arrow keys?
>
> > [!success]- Answer
> > `ESC` is bound in `viins` (to `vi-cmd-mode`) and is also the first byte of cursor-key sequences, so it is a bound prefix; `getkeymapcmd` waits `KEYTIMEOUT` hundredths of a second for more bytes, 40 by default, which is 0.4 s.
> > The lab measures 1008.8 ms for `KEYTIMEOUT=100` with a bound prefix and 0.1 ms when the longer sequence is typed at once.
> > Lowering `KEYTIMEOUT` shortens the wait but lets slow links split `ESC [ A` into `ESC` plus literal characters; removing the long `ESC` bindings with `bindkey -rpM viins '^['` removes the prefix, so no wait is needed, at the cost of arrow keys in insert mode.
> >
> > Follow-up: Does changing `KEYTIMEOUT` inside a widget affect the current line?

> [!question] L6: How do you wrap the builtin `accept-line` safely, and what goes wrong if you call `zle accept-line` from your wrapper?
>
> > [!success]- Answer
> > Define the wrapper with `zle -N accept-line my-accept-line` and have it end with `zle .accept-line`.
> > The dotted name is immortal and always the builtin; the plain name now resolves to your widget, so `zle accept-line` calls the wrapper again.
> > Do any rewriting of `BUFFER` before the call, and check the status of `.accept-line`.
> > If the wrapper is meant to be one of several, save the previous definition first with `zle -A accept-line saved-accept-line` and call that, so a plugin loaded earlier is preserved.
> >
> > Follow-up: What do the options `-f nolast` and `-w` of `zle widget` change about `WIDGET` and `LASTWIDGET` when the wrapper calls another widget?

> [!question] L6: Why does a widget bound to `^X^D` never run when the line is empty but work when the line has text, and what is the code path?
>
> > [!success]- Answer
> > In `zlecore` the editor checks `!zlell && isfirstln && !(zlereadflags & ZLRF_IGNOREEOF) && lastchar == eofchar` right after reading the key sequence and before executing the binding.
> > `^D` is the default tty EOF character, and the check uses the last byte of the sequence, so the multi-key binding is treated as EOF on an empty first line and the shell exits.
> > With text in the buffer the check fails and the widget runs (the lab shows both outcomes).
> > Rebind to a sequence that does not end in the EOF character, or change `stty eof`.
> >
> > Follow-up: Which option or flag makes the editor print `use 'exit' to exit` instead of leaving?

> [!question] L7+: How do you build a live autosuggestion that never blocks typing, queries a slow history index, and shows its result after the cursor?
>
> > [!success]- Answer
> > The slow query runs in a background process that writes its answer to a pipe; the editor stays responsive.
> > The widget side opens the read end on a descriptor (`exec {fd}< <(...)`) and registers `zle -F -w $fd handler-widget`; when data arrives the handler widget reads it and sets `POSTDISPLAY` (and a `region_highlight` entry with `P` offsets for dim text), then calls `zle -R` so the display repaints.
> > On EOF or a `hup` it removes the handler with `zle -F $fd` and closes the descriptor.
> > Each keystroke widget must cancel or ignore stale answers (tag requests), because answers can arrive after the buffer changed, and the accept widget must clear `POSTDISPLAY` when the line is accepted or it will be re-read as part of the line only if inserted explicitly.
> > Pitfalls from the manual: handlers must consume their input or the editor spins, a plain (non-widget) handler must call `zle -I` before output, and removing a handler from a signal trap is undefined.
> >
> > Follow-up: What breaks if the child exits and you forget to remove the handler?

> [!question] L7+: What fails when two plugins both define `zle-line-init` and both rebind `accept-line`, and what composition rule do you impose on a fleet?
>
> > [!success]- Answer
> > Only one widget can have each name, so the second `zle -N zle-line-init` replaces the first silently, and a second `accept-line` wrapper that calls `zle .accept-line` skips the first wrapper entirely (the dotted name is the builtin, not the previous override).
> > The rule: hooks only through `add-zle-hook-widget`, which keeps a list and calls an existing hook widget first; builtin overrides must save the previous widget with `zle -A accept-line saved-name` and call that, with `.accept-line` only at the end of the chain; widget names are prefixed; and every widget with side effects is covered by a pty test like the lab's.
> > Document that `LASTWIDGET` names hooks after startup and that `zle-line-finish` does not run for aborted lines, so state restoration cannot rely on it.
> >
> > Follow-up: How would you detect at startup that a plugin has replaced a builtin widget, and what does `$widgets` report for a user-defined one?

> [!question] L7+: How do you structure the same fuzzy-history key on zsh, bash, and fish, and what does each shell's adapter look like?
>
> > [!success]- Answer
> > Put the logic in one external program that reads the current buffer and cursor, interacts with `/dev/tty`, and prints the replacement buffer and cursor on stdout.
> > In zsh the adapter is a widget that runs the program, assigns `BUFFER` and `CURSOR`, and calls `zle reset-prompt`; in bash it is a `bind -x` command that assigns `READLINE_LINE` and `READLINE_POINT` (bash 5.3 documents that changes are reflected; bash 3.2.57 did not expose the buffer in a hand probe, so the fleet floor must be decided); in ksh93 a `KEYBD` trap rewrites `.sh.edchar`; fish uses its own binding command.
> > The shared program is testable without a terminal, the adapters are a few lines each, and POSIX gives nothing to hang the feature on, since it specifies only `set -o vi`.
> >
> > Follow-up: What must the adapter do so a failing or interrupted program leaves the user's buffer untouched?

## Related

Prerequisites: [[Zsh-Glob-Qualifiers]]

Next: [[Zsh-Completion-System]]

See also: [[Readline-and-inputrc]], [[Canonical-and-Raw-Mode]], [[Pseudo-Terminals]], [[Escape-Sequences-ECMA-48-and-xterm]], [[Terminal-Escape-Injection]], [[Zsh-Emulation-Modes]], [[Zsh-Startup-Files]], [[Zsh-versus-POSIX]], [[ksh93-Features]], [[mksh]], [[Strict-POSIX-Shells-posh-and-yash]], [[Fish]], [[Choosing-a-Shell]]

## Further reading

- [zshzle: the Zsh Line Editor](https://zsh.sourceforge.io/Doc/Release/Zsh-Line-Editor.html) - the reference for keymaps, the `zle` builtin, the special parameters, the hooks, and the standard widgets; every behavior in this note not marked as source or lab comes from it.
- [Zsh Modules: zsh/zpty, zsh/zleparameter, zsh/terminfo](https://zsh.sourceforge.io/Doc/Release/Zsh-Modules.html) - `zpty` is how the lab types at a real editor; `zleparameter` provides `$widgets` and `$keymaps`.
- [`Src/Zle/zle_main.c`](https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_main.c) - `zleread`, `zlecore`, `execzlefunc`, `redrawhook`, and the `zle -F` handling in `raw_getbyte`.
- [`Src/Zle/zle_thingy.c`](https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_thingy.c) - thingies, widgets, the immortal dotted names, and every `zle` option in `bin_zle*`.
- [`Src/Zle/zle_keymap.c`](https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_keymap.c) - `getkeymapcmd`, `getkeycmd`, `selectkeymap`: key-sequence reading, prefix timeout, the 20-hop limit, and the keymap-select hook.
- [`Src/Zle/zle_params.c`](https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/zle_params.c) - the setters and getters behind `BUFFER`, `CURSOR`, `NUMERIC` and the local scope of the special parameters.
- [zsh `NEWS`](https://raw.githubusercontent.com/zsh-users/zsh/master/NEWS) - when stdin for widgets, bracketed paste, paste highlighting, `ZLE_RECURSIVE` and the 5.10 default-keymap change arrived.
- [POSIX.1-2024 `sh`, Command Line Editing](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html) - the whole of the standard's editing specification: `set -o vi`.
- [yash: Bindkey built-in](https://magicant.github.io/yash/doc/_bindkey.html) - the fixed-command model of key binding, and its exclusion from the POSIXly-correct mode.
- [ksh93u+m `sh.1`, Key Bindings and `.sh.edchar`](https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh.1) - the `KEYBD` trap, the closest ksh93 analogue to a widget.
- [mksh `mksh.1`, `bind`](https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1) - mksh binds editing commands and macros, not shell code.
