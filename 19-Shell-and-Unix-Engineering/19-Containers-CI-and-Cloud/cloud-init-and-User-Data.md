---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/canonical/cloud-init/main/doc/rtd/explanation/boot.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/main/doc/rtd/explanation/first_boot.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/main/doc/rtd/explanation/format/mime.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/main/doc/rtd/explanation/format/boothook.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/main/doc/rtd/explanation/format/user-data-script.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/main/doc/rtd/reference/config-format-headers.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/howto/debugging.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/howto/rerun_cloud_init.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/reference/yaml_examples/boot_cmds.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/module-docs/cc_runcmd/data.yaml"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/handlers/__init__.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/handlers/shell_script.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/handlers/boot_hook.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/user_data.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/util.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/subp.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/helpers.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/config/modules.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/config/cc_scripts_user.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/config/cc_runcmd.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/config/cc_bootcmd.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/cmd/main.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/config/cloud.cfg.tmpl"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/config/cloud.cfg.d/05_logging.cfg"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/tools/cloud-init-per"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/systemd/cloud-final.service"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/systemd/cloud-init-main.service.tmpl"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html"
  - "https://cloud.google.com/compute/docs/instances/startup-scripts/linux"
  - "https://learn.microsoft.com/en-us/azure/virtual-machines/custom-data"
  - "https://api.github.com/repos/canonical/cloud-init/releases/tags/26.2"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/reference/datasources/ec2.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/reference/datasources/gce.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/explanation/return_codes.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/explanation/first_boot.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/reference/user_files.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/module-docs/cc_bootcmd/data.yaml"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/stages.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/systemd/cloud-init-local.service.tmpl"
  - "https://raw.githubusercontent.com/canonical/cloud-init/24.4/systemd/cloud-final.service"
  - "https://gitlab.com/redhat/centos-stream/rpms/bash/-/raw/c10s/bash.spec"
  - "https://src.fedoraproject.org/rpms/bash/raw/rawhide/f/bash.spec"
  - "https://sources.debian.org/src/dash/0.5.12-12/debian/patches/"
  - "https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/configuring-instance-metadata-options.html"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/explanation/instancedata.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/config/schema.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/reference/cli.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/explanation/vendordata.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/doc/rtd/reference/merging.rst"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/config/cc_scripts_vendor.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/config/cc_scripts_per_boot.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/mergers/__init__.py"
  - "https://raw.githubusercontent.com/canonical/cloud-init/26.2/cloudinit/mergers/m_dict.py"
---

# cloud-init and User Data

> [!summary] Claim
> User data is a blob that cloud-init types by its first bytes, writes into per-instance directories, and runs as root by a direct `execve` in the final boot stage, exactly once per instance, so the first byte of the blob, the `sh` behind `#!/bin/sh`, and the exit status of the last command decide whether your first-boot script runs, fails, or fails silently.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).
Facts about cloud-init are as of 2026-11 and were read from release 26.2 (published 2026-07-29) unless a line says "main".

## TL;DR

- Mechanism: the datasource hands cloud-init one opaque blob; `type_from_starts_with` picks a handler from its first bytes; the shell-script handler writes the part to `/var/lib/cloud/instance/scripts/` with mode 0700; the `scripts_user` module runs that directory in sorted order, with no shell in between, in the final stage (cloud-init 26.2 `handlers/__init__.py`, `cc_scripts_user.py`, `subp.py`).
- Rule: a script's first two bytes must be `#!`, its interpreter must be the one you tested with, and the whole thing must be idempotent, because the per-instance semaphore is written before the module runs and a failed script is never retried on that instance (`helpers.py`, `Runners.run`).
- Trap: `runcmd` is a string list interpreted by `/bin/sh` with no `set -e`, so a failing item is invisible and the exit status is the last item's; on Debian and Ubuntu that `sh` is dash, so a bash-ism in a `runcmd` string fails alone and quietly (lab tests 9 and 22).
- Portability: `#!` handling is a kernel feature that POSIX leaves unspecified (POSIX.1-2024 XCU 2.1); a shell falls back to `sh` on `ENOEXEC` (XCU 2.9.1.4) but cloud-init does not, so a file with a leading blank line is typed as a script and then fails to exec (lab test 10).
- When not to use it: for anything over the platform limit (16 KB on EC2, 64 KB on Azure, 256 KB on GCE), anything long-running, anything secret, or anything that must be reproducible; bake an image or pull a versioned bundle and let user data only bootstrap.

## Mental model

```mermaid
flowchart LR
  DS["Datasource<br/>IMDS URL, ovf-env.xml,<br/>or NoCloud seed"] --> LOC["Local stage<br/>find datasource,<br/>render network config"]
  LOC --> NET["Network stage<br/>type the blob, run handlers,<br/>boothook, bootcmd"]
  NET --> DIR["instance/scripts/<br/>part-NNN and runcmd,<br/>mode 0700"]
  NET --> CFG["Config stage<br/>runcmd writes its script"]
  CFG --> DIR
  DIR --> FIN["Final stage<br/>packages, then scripts_user:<br/>run-parts, direct execve"]
  FIN --> LOG["cloud-init-output.log<br/>and the console"]
  SEM["sem/config_scripts_user<br/>written before the run"] --> FIN
```

The datasource delivers the blob during the local and network stages, and the network stage types it and lets each handler act on its part: boothooks and `bootcmd` run immediately, while a user script is only written to the instance's `scripts` directory.
The config stage adds one more file there when the cloud-config has a `runcmd` key.
The final stage installs packages first and only then runs `scripts_user`, which executes every file in that directory by name order and records a failure per file without stopping.
The semaphore under `sem/` is created when the module's lock is taken, before the scripts run, which is why a reboot does not run them again; output goes to `cloud-init-output.log` and to the console.

## How it works

### Delivery and size

A datasource is the platform adapter that fetches the blob and the instance metadata.
On EC2 the blob comes from `GET http://169.254.169.254/2009-04-04/user-data` (cloud-init 26.2 EC2 datasource docs), and the console and API take it base64-encoded with a 16 KB limit before encoding (AWS user guide, retrieved 2026-11-28).
On Azure the blob arrives base64-encoded in `ovf-env.xml` inside an element named `UserData` or `CustomData`, and custom data is limited to 64 KB (cloud-init 26.2 Azure datasource docs; Microsoft Learn custom data page, retrieved 2026-11-28).
On GCE cloud-init reads the `user-data` metadata key (cloud-init 26.2 GCE datasource docs); the separate `startup-script` key is read and started by the Google guest agent (`google_metadata_script_runner`, unit `google-startup-scripts.service`), not by cloud-init (Compute Engine startup scripts page, retrieved 2026-11-28).
With NoCloud the blob is a local file or seed, which is also the right way to test locally.

### Typing the blob

`convert_string` in `user_data.py` does three things in order.
It decompresses gzip if the bytes are gzip (`util.decomp_gzip`, which returns the input unchanged if decompression fails).
It treats the blob as a MIME message if the lower-cased first 4096 bytes contain `mime-version:` (`b"mime-version:" in bdata[0:4096].lower()`), anywhere and not only in a header.
Otherwise it wraps the whole blob as one part of type `text/x-not-multipart`.

For each part whose declared type is `text/plain`, `text/x-not-multipart`, or `text/x-shellscript`, `_process_msg` then calls `type_from_starts_with`.
That function decodes the payload as UTF-8, lower-cases it, applies Python's `str.lstrip`, and returns the type of the longest prefix in `INCLUSION_TYPES_MAP` that matches.
A part with a declared type of `text/x-shellscript` is re-sniffed on purpose, because "all shellscript payloads must have a #! header" (comment in `_process_msg`).

| Prefix (after lower-casing and lstrip) | Content type | Handler action |
| --- | --- | --- |
| `#!` | `text/x-shellscript` | write to `instance/scripts`, run by `scripts_user` |
| `#cloud-config` | `text/cloud-config` | merged into the config; modules such as `runcmd` act on it |
| `#cloud-boothook` | `text/cloud-boothook` | write and run during the network stage, every boot |
| `#include`, `#include-once` | `text/x-include-url`, `text/x-include-once-url` | fetch each URL line (timeout 5 s, 10 retries) and re-type the result |
| `#cloud-config-archive` | `text/cloud-config-archive` | explode into parts |
| `#cloud-config-jsonp` | `text/cloud-config-jsonp` | a JSON-patch form of cloud-config, handled with the cloud-config parts |
| `## template: jinja` | `text/jinja2` | render with instance data, then re-type |
| `#part-handler` | `text/part-handler` | write a Python handler and register it |
| `text/x-shellscript-per-boot`, `-per-instance`, `-per-once` | same | only inside MIME (source comment: "the prefix doesn't matter because these are for types that can only be used as part of a MIME message"); write to `/var/lib/cloud/scripts/per-*` |

Three consequences follow from reading the code, and the lab models each of them (tests 1 to 5).
The longest prefix wins, so `#cloud-config-archive` is not `#cloud-config`.
There is no word boundary, so `#cloud-configuration` is typed as cloud-config and `#includes are great` as an include.
A payload that matches nothing is not an error: it is logged as "Unhandled non-multipart (text/x-not-multipart) userdata" with the start of its first line, cut to 24 characters (`_extract_first_or_bytes(payload, 24)`), and nothing runs.

Python's `lstrip` removes Unicode white space, so leading blank lines, spaces, and also U+00A0 and the control characters 0x1c to 0x1f are skipped when typing (checked with Python 3.15 on the host, not through cloud-init).
It does not remove U+FEFF, so a UTF-8 byte order mark makes the prefix match fail: typing sees the three-byte mark U+FEFF in front of `#!` (checked the same way).

### Handlers write; the kernel executes

`ShellScriptPartHandler` (`handlers/shell_script.py`) runs `util.dos2unix` on the payload, cleans the filename with `util.clean_filename`, and writes the file with mode 0700.
`clean_filename` maps `/` to `_` and keeps only `_-.()` and ASCII letters and digits.
`dos2unix` converts only if the first line ends in CR LF: `pos = contents.find("\n"); if pos <= 0 or contents[pos - 1] != "\r": return contents` (`util.py`).
A file whose first line ends in LF but whose later lines end in CR LF is therefore written unchanged, and a file whose first line is empty is also unchanged (lab test 13).

Nothing in this path adds a shell.
`subp.runparts` lists the directory with `sorted(os.listdir(dirp))`, keeps entries for which `os.path.isfile(p) and os.access(p, os.X_OK)` is true, and calls `subp.subp(prefix + [exe_path], capture=False)`, whose default is `shell=False` (`subp.py`).
Python's `subprocess` then calls `execve(2)` on the path, so what happens next is the kernel's `#!` handling, not a shell's.
Linux's `load_script` in `fs/binfmt_script.c` requires bytes 0 and 1 to be `#!`, returns `-ENOEXEC` otherwise, reads the interpreter up to the first newline, and trims only spaces and tabs from its end, so a carriage return stays in the interpreter path.
The first `BINPRM_BUF_SIZE` bytes of the file are all the kernel reads for the line, and that constant is 256 (`include/uapi/linux/binfmts.h`).
If the interpreter path is cut off by that limit the kernel returns `-ENOEXEC`, while a cut-off argument is tolerated (comments in `load_script`).
The same two failures were measured here with a small C `execve` probe on macOS: a file starting with a newline gives `ENOEXEC` (errno 8), and `#!/bin/sh` followed by CR LF gives `ENOENT` (errno 2) (lab tests 10 and 12, run under macOS bash 3.2.57; the Linux result for the CR case is from reading `binfmt_script.c`).

A shell behaves differently on the same bytes.
POSIX.1-2024 XCU 2.9.1.4 says that if `execl` fails with `ENOEXEC` the shell executes the file as if it were the first operand of a new shell, and that it may refuse a file that cannot be a script, with status 126.
Every shell tried here but one ran the leading-blank-line file and the no-`#!` file successfully through that fallback (lab tests 10 and 11 under bash 3.2.57; by hand under bash 5.3.15, macOS `/bin/dash`, Homebrew dash 0.5.13.5, zsh 5.9.2 native and `--emulate sh`, and ksh93u+; and in the shell matrix under dash 0.5.12, bash, mksh, posh, yash, BusyBox ash 1.37.0, and zsh on Debian 13 and Alpine 3.22).
The exception, measured in the shell matrix on Debian 13 (aarch64), is ksh93u+m 1.0.10, whose fallback corrupts the heap, so the outcome depends on the memory layout and with it on the size of the environment.
Run from a plain bash with a 152-byte environment it aborted with `realloc(): invalid pointer` (status 262 inside ksh93, 134 as the parent shell sees it); with one 1600-byte variable added it died of SIGSEGV (139) with no output; under bats in the rebuilt image (2026-12-06) it ran both files and exited 0.
Lab tests 10, 11, and 16 accept exactly those three outcomes for ksh93u+m and require the fallback everywhere else.
So a script that works when you type its path in a terminal can still fail under cloud-init, and this is the single most common reason that "it ran by hand but not at boot".

### Boothooks, `bootcmd`, and `runcmd`

A boothook is typed as `#cloud-boothook`, stripped of that prefix, `lstrip`ped, written with mode 0700, and executed immediately by `subp.subp([filepath], ...)` with `INSTANCE_ID` in the environment (`handlers/boot_hook.py`).
Because the file is `lstrip`ped, a leading blank line before the `#!` is harmless in a boothook and fatal in a plain user script.
The handler's frequency is `PER_ALWAYS`, and an execution error is logged but does not stop boot.
It runs in the network stage, before cloud-init's modules, every boot (boothook documentation).

`runcmd` and `bootcmd` both use `util.shellify`.
It emits `#!/bin/sh`, then each string item unchanged, then each list item with every argument wrapped in single quotes and every embedded single quote written as `'\''`; a null item is skipped; there is no `set -e` anywhere (`util.py`; lab tests 6 to 9).
`cc_runcmd` writes that text to `instance/scripts/runcmd` with mode 0700 and does nothing else, and `scripts_user` runs it later (`cc_runcmd.py`, and the `cc_runcmd` module description).
So a `runcmd` key becomes a file named `runcmd` that `runparts` runs in plain name order with the user's own scripts, after any file whose name sorts lower.
`cc_bootcmd` instead writes a temporary `.sh` file and runs `subp.subp(["/bin/sh", tmpf.name], ...)` at once, in `cloud_init_modules`, on every boot (`cc_bootcmd.py`, frequency `PER_ALWAYS`).

### Stage order and the systemd shims

`config/cloud.cfg.tmpl` fixes the module order (release 26.2).
In `cloud_init_modules`: `seed_random`, `bootcmd`, `write_files`, then disk, host, user and SSH modules.
In `cloud_config_modules`: package-manager setup, `ntp`, `timezone`, `raspberry_pi`, `disable_ec2_metadata`, `runcmd`, and last `byobu` (some entries are included only for some distributions by the template).
In `cloud_final_modules`: `package_update_upgrade_install`, `fan`, `landscape`, `lxd`, `ubuntu_drivers`, `write_files_deferred`, configuration-management modules, `reset_rmc`, `scripts_vendor`, `scripts_per_once`, `scripts_per_boot`, `scripts_per_instance`, `scripts_user`, then `ssh_authkey_fingerprints`, `keys_to_console`, `install_hotplug`, `phone_home`, `final_message`, `power_state_change`.
So `packages:` is installed before any user script runs, and `scripts_user` is near the end of the final stage.

The four stage units are shims.
Each runs `sh -c 'echo "start" | nc -U /run/cloud-init/share/<stage>.sock | sh'`, which asks one long-lived `cloud-init --all-stages` process (unit `cloud-init-main.service`, `Type=notify`, `TimeoutStartSec=infinity`) to run the stage, and pipes the reply into `sh` so the process can return a message and an exit code to systemd (release 26.2 unit files; 24.4 has the same shape with a different client, `echo "start" | netcat -Uu -W1 /run/cloud-init/share/final.sock -s /run/cloud-init/share/final-return.sock | sh`).
`cloud-final.service` has `After=network-online.target time-sync.target cloud-config.service rc-local.service`, `After=multi-user.target`, `Before=apt-daily.service`, `TimeoutSec=0`, and `StandardOutput=journal+console`.
`TimeoutSec=0` means systemd never times the stage out, so one script that never returns holds the stage forever.

### Frequency and first-boot detection

Each config module has a frequency; `scripts_user`, `scripts_per_instance`, and `runcmd` are `PER_INSTANCE`, and `bootcmd` is `PER_ALWAYS` (module `meta` dictionaries).
`Runners.run` in `helpers.py` checks for a semaphore file, and if there is none it creates one and then calls the module function.
For `PER_INSTANCE` the file is `/var/lib/cloud/instance/sem/config_scripts_user`; for `PER_ONCE` it is `.../sem/<name>.once` under `/var/lib/cloud/sem`; dashes in the name become underscores (`canon_sem_name`).
The creation happens inside `FileSemaphores._acquire`, which runs before the functor, and `modules.py` calls `cc.run(run_name, mod.handle, func_args, freq=freq)` without `clear_on_fail`, so a module that raises still leaves its semaphore behind.
`_run_modules` catches the exception, appends it to a failure list, and goes on to the next module.
The result is that a failed `scripts_user` is not retried on reboot of the same instance, and the exit status of `cloud-init status` becomes 2 (recoverable error) since 23.4 (return-codes and failure-states documentation).

Which semaphore directory applies depends on the instance ID.
By default cloud-init compares the cached instance ID with the one the datasource reports, and a mismatch means a new instance and a first boot (`manual_cache_clean: false`, called `check`).
With `manual_cache_clean: true` it trusts the cache unconditionally; then an image captured from that instance without `cloud-init clean` never sees a first boot, so per-instance configuration is skipped and SSH host keys are not rotated (first-boot documentation).
In `main.py`, the init stage runs `consume_data` once under a `PER_INSTANCE` semaphore and, when it had already run, calls `init.consume_data(PER_ALWAYS)`, which is why the always-handlers (boothook, per-boot scripts) run on every boot and the per-instance handlers do not.

`cloud-init-per` is the shell-level version of the same idea (`tools/cloud-init-per`, 26.2).
It runs `"$@"`, then writes `ret<TAB>epoch` to a semaphore file named `bootper.<name>.<freq>` whatever `ret` was, so for `once` and `instance` a command that failed is recorded as done and never run again; the lab models this in `per.sh` (tests 18 to 21).
The name has dashes turned into underscores by `sed 's/-/_/g'` and must not contain a slash.

### Vendor data, per-boot scripts, and merging

Vendor data is a second blob from the entity that launches the instance, typed and handled by the same rules as user data (cloud-init 26.2 vendor-data documentation).
Its scripts are written to `instance/scripts/vendor` instead of `instance/scripts`, so the two sets cannot collide, and `scripts_vendor` runs that directory with the same `subp.runparts` before `scripts_user` does, with an optional `vendor_data.prefix` command list put in front of each script (`cc_scripts_vendor.py`).
The user keeps the final say: vendor data runs only on first boot by default, the user can disable it or exclude a content type with `vendordata: {excluded: 'text/part-handler'}`, and user cloud-config is merged over vendor cloud-config.
`scripts_per_boot` is the same shape with `/var/lib/cloud/scripts/per-boot` as the directory, so it runs on every boot and is the place the `text/x-shellscript-per-boot` MIME type from the table lands (`cc_scripts_per_boot.py`).

When two cloud-config parts define the same key, the merge is not a concatenation by default.
The default merge string is `list()+dict()+str()`, and the dictionary merger's default method is `no_replace`: a key that is already present keeps its value, and a list under it is not merged unless `recurse_list` is set (`mergers/__init__.py`, `m_dict.py` `merge_same_key`; the Dict section of the cloud-init 26.2 merging documentation says `no_replace` is enabled by default).
So a `runcmd` list in a later cloud-config part is dropped when an earlier part already defined `runcmd`; to concatenate, select the list merger's `append` with a `merge_how` key or a `Merge-Type` MIME header, the documentation's `runcmd` example shows the appended result.

### Output and observability

`config/cloud.cfg.d/05_logging.cfg` sets `output: {all: '| tee -a /var/log/cloud-init-output.log'}`, and the unit has `StandardOutput=journal+console`, so a script's stdout and stderr land in `/var/log/cloud-init-output.log` and on the console (`user_files.rst`: "Output from user scripts goes here").
`/var/log/cloud-init.log` is the debug log, and `/run/cloud-init/ds-identify.log` explains why cloud-init did or did not start.
`cloud-init status --long` shows `extended_status`, `boot_status_code`, `errors`, and `recoverable_errors` (debugging documentation); `cloud-init status --wait` blocks until completion and exits 0, 1, or 2.
`cloud-init schema --system --annotate` validates a cloud-config, and `cloud-init devel make-mime -a script.sh:x-shellscript -a conf.yaml:cloud-config` builds a MIME archive.

## Numbers and limits

| Quantity | Value | Source and date |
| --- | --- | --- |
| EC2 user data size | 16 KB before base64 | AWS EC2 user guide, retrieved 2026-11-28 |
| Azure custom data size | 64 KB, base64-encoded by the caller | Microsoft Learn, retrieved 2026-11-28 |
| GCE `startup-script` size | up to 256 KB; larger goes in `startup-script-url` | Compute Engine docs, retrieved 2026-11-28 |
| Kernel `#!` buffer | `BINPRM_BUF_SIZE` is 256 bytes; a cut-off interpreter path is `ENOEXEC` | Linux `binfmts.h` and `binfmt_script.c`, master, 2026-11-28 |
| MIME sniff window | first 4096 bytes, case-insensitive `mime-version:` | cloud-init 26.2 `user_data.py`, `convert_string` |
| Type sniff prefix | longest of 12 table prefixes after lstrip; the first line, cut to 24 characters, shown in the "Unhandled" warning | cloud-init 26.2 `handlers/__init__.py` |
| `#include` fetch | timeout 5 s, 10 retries per URL | cloud-init 26.2 `user_data.py`, `_do_include` |
| Script file mode | 0700 for user scripts, boothooks, and the `runcmd` file | cloud-init 26.2 handlers and `cc_runcmd.py` |
| EC2 datasource defaults | `max_wait` 120 s, `timeout` 50 s | cloud-init 26.2 EC2 datasource docs |
| GCE datasource defaults | 5 retries, 1 s between | cloud-init 26.2 GCE datasource docs |
| `cloud-init status` exit codes | 0 success, 1 unrecoverable, 2 recoverable (since 23.4) | cloud-init return-codes docs |
| `cloud-final.service` timeout | `TimeoutSec=0` (none) | cloud-init 26.2 unit file |
| Lab: execve of a file starting with a newline | `ENOEXEC`, status 126 | produced by lab test 10, macOS bash 3.2.57 host, 2026-11-28 |
| Lab: `#!/bin/sh` then CR LF | `ENOENT`, status 127 | produced by lab test 12, same host |

## Portability

The middle column comes from the lab probe `sh-features.sh` (test 22), run under each shell; the last from tests 10 and 11 and from running the same two files (a leading blank line before `#!`, and no `#!` line) as a command.
Rows marked "shell matrix" were measured by running the probe and the two files in the Debian 13 and Alpine 3.22 matrix images; the full lab has not yet run there.

| Interpreter | pipefail, `$'..'`, here-string, `[[`, brace expansion | `ENOEXEC` fallback when run as a command |
| --- | --- | --- |
| POSIX sh (POSIX.1-2024) | pipefail yes (XCU 2.9.2); `$'..'` yes (XCU 2.2.4); here-string, `[[`, brace expansion not specified | required (XCU 2.9.1.4) |
| macOS bash 3.2.57 as `sh` | yes, yes, yes, yes, yes (lab test 22) | yes (lab tests 10, 11) |
| bash 5.3.15 | yes, yes, yes, yes, yes (by hand) | yes (by hand) |
| zsh 5.9.2 native | yes, yes, yes, yes, yes (by hand) | yes (by hand) |
| zsh 5.9.2 `--emulate sh` | yes, yes, yes, yes, no (by hand; brace expansion is off) | yes (by hand) |
| dash 0.5.12-12 (Debian 13 `sh`) | yes, no, no, no, no (shell matrix; pipefail comes from Debian's patch `0021-jobs-Implement-pipefail-option.patch`) | yes (shell matrix) |
| dash 0.5.12 (Alpine 3.22 package) | no, no, no, yes, no (shell matrix; `[[` succeeds only because BusyBox installs a `/usr/bin/[[` applet that dash runs as an external command) | yes (shell matrix) |
| dash, macOS `/bin/dash` | no, no, no, no, no (by hand) | yes (by hand) |
| dash 0.5.13.5 (Homebrew) | yes, yes, no, no, no (by hand) | yes (by hand) |
| ksh93u+ 2012 (macOS) | yes, yes, yes, yes, yes (by hand) | yes (by hand) |
| ksh93u+m 1.0.10 (Debian 13) | yes, yes, yes, yes, yes (shell matrix) | depends on the environment: aborts with `realloc(): invalid pointer` (134 to its parent), dies of SIGSEGV (139), or falls back and runs the file, by memory layout (shell matrix, aarch64; lab tests 10, 11, 16) |
| mksh R59 (Debian 13 and Alpine 3.22) | yes, yes, yes, yes, yes (shell matrix) | yes (shell matrix) |
| yash 2.58.1 (Alpine 3.22) | yes, yes, yes, yes, no (shell matrix) | yes (shell matrix) |
| BusyBox ash 1.37.0 (Alpine `sh`, also on Debian) | yes, yes, no, yes, no (shell matrix) | yes (shell matrix) |
| posh 0.14.1 (Debian 13) | no, no, no, no, no (shell matrix) | yes (shell matrix) |

| Utility | Fact | Evidence |
| --- | --- | --- |
| awk, for the CR LF rule model | the one-true-awk 20200816 and gawk both pass lab test 13 | lab run, `lab_awks` on this host |
| awk, mawk 1.3.4, BusyBox awk, one-true-awk 2025-01-16, gawk 5.2.1 | `dos2unix-first.sh` gives the four outputs test 13 expects under each | run by hand in the Debian 13 matrix image |
| `ls -A`, `head -c`, `wc -l` | BSD versions on macOS ran in the lab; GNU and BusyBox not yet run | lab run |

Which interpreter is `sh` on the instance is a property of the image and not of cloud-init.
In the shell matrix, Debian's `sh` is dash 0.5.12 and Alpine's is BusyBox ash 1.37.0.
On RHEL and Fedora `/bin/sh` is bash: the bash package runs `ln -sf bash %{buildroot}%{_bindir}/sh` and declares `Provides: /bin/sh` (CentOS Stream 10 and Fedora `bash.spec`, retrieved 2026-11-28).
Amazon Linux does the same: `/bin/sh` is a symlink to `bash` in the `amazonlinux:2` and `amazonlinux:2023` container images (listed with `ls -l /bin/sh`, as of 2026-11).
Ubuntu 22.04 (dash 0.5.11) and 24.04 (dash 0.5.12-6ubuntu5) keep `/bin/sh` as dash, and both reject `set -o pipefail` and `[[` (run in the `ubuntu:22.04` and `ubuntu:24.04` images, as of 2026-11).
The robust rule is to name your interpreter in the first line and to test with the same image.

## Worked example

The lab is [lab](../labs/19-cloud-init-and-user-data/).
It contains models of cloud-init's typing step (`userdata-type.sh`), `shellify` (`shellify.sh`), `runparts` (`runparts.sh`), the CR LF rule (`dos2unix-first.sh`) and `cloud-init-per` (`per.sh`), a C probe that calls `execve` directly (`execprobe.c`), and a probe of which bash-isms `sh` accepts (`sh-features.sh`).
They are models written from the source cited above; nothing in the lab runs cloud-init.

This is `execprobe.c` without its header comment; it does what Python's `subprocess` does when `scripts_user` runs a file:

```c
#include <errno.h>
#include <stdio.h>
#include <unistd.h>

extern char **environ;

int main(int argc, char **argv) {
  const char *name;

  if (argc < 2) {
    fputs("usage: execprobe PATH [ARG...]\n", stderr);
    return 2;
  }
  execve(argv[1], argv + 1, environ);
  switch (errno) {
  case ENOEXEC:
    name = "ENOEXEC";
    break;
  case ENOENT:
    name = "ENOENT";
    break;
  case EACCES:
    name = "EACCES";
    break;
  default:
    name = "other";
    break;
  }
  fprintf(stderr, "execprobe: execve %s: %s\n", argv[1], name);
  return errno == ENOENT ? 127 : 126;
}
```

This is the core loop of `runparts.sh` (simplified excerpt: the usage check and the comments are left out):

```sh
failed=
nfailed=0
attempted=0
list=$(mktemp) || exit 2
trap 'rm -f "$list"' EXIT
{
  unset CLICOLOR CLICOLOR_FORCE
  LC_ALL=C ls -A "$dir"
} >"$list"
while IFS= read -r name <&3; do
  [ -n "$name" ] || continue
  file=$dir/$name
  if [ -f "$file" ] && [ -x "$file" ]; then
    attempted=$((attempted + 1))
    "$exec_prog" "$file" 3<&-
    rc=$?
    if [ "$rc" -ne 0 ]; then
      failed=${failed:+$failed,}$name
      nfailed=$((nfailed + 1))
    fi
  elif [ -f "$file" ]; then
    echo "skipping $file as its not executable or the underlying file system is mounted without executable permissions." >&2
  fi
done 3<"$list"
rm -f "$list"
if [ "$nfailed" -gt 0 ] && [ "$attempted" -gt 0 ]; then
  echo "Runparts: $nfailed failures ($failed) in $attempted attempted commands" >&2
  exit 1
fi
```

macOS `/bin/ls` with `CLICOLOR_FORCE` set writes ANSI color around some names even when stdout is a pipe, measured as the bytes `1b 5b 33 31 6d` before an executable name.
The model unsets `CLICOLOR` and `CLICOLOR_FORCE` for that listing so each name is the filename.
Alpine BusyBox `ls` and Debian GNU `ls`, with those same variables set, print plain filenames to a pipe.
Native zsh does not split an unquoted expansion, so the names are read one per line instead of from a `for` loop.
A pipeline would run that loop in a subshell in other shells and the failure count would stay zero.
Native zsh also does not split `AWK`, so `dos2unix-first.sh` turns on `SH_WORD_SPLIT` when `ZSH_VERSION` is set.
That is what lets `AWK='busybox awk'` run under Alpine zsh 5.9.

Test 15 builds a directory with `.hidden`, `10-first`, `20-fail` (which prints `second` and exits 3), `30-last`, a non-executable `readme`, a subdirectory `40-subdir`, and `runcmd`, and asserts this exact output and status 1:

```text
hidden
first
second
last
skipping DIR/readme as its not executable or the underlying file system is mounted without executable permissions.
runcmd-ran
Runparts: 1 failures (20-fail) in 5 attempted commands
```

Test 16 shows the trap from the shell's side: a file `echo ran-without-shebang` with mode 0755 makes `runparts.sh` print these two lines and exit 1, while the shell under test runs the same path successfully:

```text
execprobe: execve DIR/10-noshebang: ENOEXEC
Runparts: 1 failures (10-noshebang) in 1 attempted commands
```

The one lab run, `LAB_SHELL=sh bats -t` under macOS bash 3.2.57 in POSIX mode on 2026-11-28, printed:

```text
1..22
ok 1 userdata-type maps each documented header to its content type
ok 2 userdata-type tries the longest prefix first
ok 3 userdata-type ignores case and leading white space but needs the header first
ok 4 userdata-type matches a prefix with no word boundary
ok 5 userdata-type sniffs MIME-Version in the first 4096 bytes only
ok 6 shellify writes a #!/bin/sh header and passes a string item through for sh to interpret
ok 7 shellify quotes every argument of a list item so nothing is expanded or split
ok 8 shellify skips a null item and rejects an unknown item kind
ok 9 the generated script has no errexit, so its status is the status of its last item
ok 10 execve needs #! at byte 0, although the typing step and every shell accept a leading blank line
ok 11 execve fails with ENOEXEC for a file with no #! line, and POSIX makes the shell fall back to sh
ok 12 a missing interpreter is ENOENT (status 127), and a CR after the interpreter makes it missing
ok 13 dos2unix-first converts only when the first line ends in CR LF, in every awk
ok 14 a CRLF script cannot be exec'd until dos2unix-first converts it
ok 15 runparts runs in name order, dot files included, continues past a failure, and reports once
ok 16 runparts counts a file with no #! line as a failure, though a shell would have run it
ok 17 runparts succeeds quietly when every script succeeds and skips a missing directory
ok 18 per once runs the command a single time across invocations
ok 19 per records a failed command as done and never retries it
ok 20 per always runs every time, and an instance semaphore is per instance while once is not
ok 21 per turns dashes in the name into underscores and rejects a slash and an unknown frequency
ok 22 sh-features reports which bash-isms the shell under test accepts
```

A first-boot script written with those results in mind has its interpreter on line 1, no leading bytes, LF line endings, an early exit on any failure, and its own log.
This one is not part of the lab and was not run:

```bash
#!/bin/bash
# user data for one instance; keep it small and let it fetch a versioned bundle
set -Eeuo pipefail
exec > >(tee -a /var/log/first-boot.log) 2>&1
trap 'echo "first-boot failed at line $LINENO" >&2' ERR

marker=/var/lib/first-boot.done
[ -e "$marker" ] && exit 0

# network-online and time sync are already ordered before cloud-final.service
install -d -m 0755 /opt/app
# fetch, verify, and unpack a pinned artifact here; never put secrets in this file

touch "$marker"
```

## Pitfalls

> [!warning] Anything before the `#!`
> Trigger: user data that starts with a blank line, a space, or a byte order mark, often from a heredoc or an editor.
> Symptom: with a blank line or space, the typing step accepts it (it `lstrip`s) and `runparts` fails with `Runparts: 1 failures (...) in 1 attempted commands`, because `execve` returns `ENOEXEC`; with a byte order mark the typing step finds no prefix and logs "Unhandled non-multipart (text/x-not-multipart) userdata".
> Fix: make `#!` bytes 0 and 1 of the blob, and check with `head -c 2 user-data | od -c` (cloud-init 26.2 `user_data.py`, `handlers/__init__.py`; Linux `fs/binfmt_script.c`; lab tests 3 and 10; the byte-order-mark case was checked in Python and not through cloud-init).

> [!warning] CR LF line endings
> Trigger: a script saved on Windows or by a tool that normalises to CR LF.
> Symptom: if the first line ends in CR LF, cloud-init converts the whole script (`dos2unix`) and all is well; if the first line ends in LF and a later line in CR LF, nothing is converted and commands fail with `\r` in their arguments; if the converter is bypassed (a script delivered by `write_files` and run by `runcmd`), a `#!/bin/sh` line that ends in CR LF makes `execve` look for an interpreter named `/bin/sh` plus a carriage return and fail with `ENOENT`.
> Fix: store the script with LF endings, enforce it with `.gitattributes` (`*.sh text eol=lf`), and verify with `file script.sh` (cloud-init 26.2 `util.py`, `dos2unix`; lab tests 12 to 14).

> [!warning] `runcmd` is `sh`, and `sh` is not bash
> Trigger: a `runcmd` string that uses `[[ ]]`, `<<<`, brace expansion, `source`, arrays, or `set -o pipefail`, tested on an Amazon, RHEL, or macOS shell and run on Debian or Ubuntu.
> Symptom: that one item fails with a syntax error or "not found" in `cloud-init-output.log`, the other items still run, and cloud-init reports success; dash 0.5.12 has no `$'..'`, here-string, `[[`, or brace expansion (shell matrix), and `set -o pipefail` works only in builds that carry it: Debian 13's dash 0.5.12-12 accepts it through a Debian patch, while Alpine's dash 0.5.12 and the macOS `/bin/dash` reject it (shell matrix and by hand).
> Fix: use POSIX constructs in `runcmd`, or put the commands in a script whose first line is `#!/bin/bash` (cloud-init `cc_runcmd` description: "interpreted by `sh`"; lab tests 6 and 22).

> [!warning] No `set -e` in `runcmd`, and the status is the last item's
> Trigger: a `runcmd` list in which an early command fails, such as a download or a `mount`.
> Symptom: later items run against missing files, and the script's exit status is that of the last item, so `scripts_user` sees success and `cloud-init status` exits 0 (lab test 9).
> Fix: write one script with `set -eu` and a trap, or chain dependent commands with `&&`, and have the script write an explicit success marker.

> [!warning] A failed first-boot script is never retried
> Trigger: a transient failure such as a package mirror outage or a metadata race.
> Symptom: the semaphore `instance/sem/config_scripts_user` exists before the module ran, so a reboot does not retry; `cloud-init-per once` has the same shape, because it writes the semaphore after the command whatever its status (cloud-init 26.2 `helpers.py` `_acquire`, `modules.py`, `tools/cloud-init-per`; lab tests 19 and 15).
> Fix: retry inside the script with a bound, make every step idempotent, record success only at the end, and expose the failure through a health signal rather than a log line; to re-run on a test instance use `cloud-init clean --logs --reboot` and never on production (rerun documentation).

> [!warning] A script that never returns blocks the instance
> Trigger: a foreground server, an interactive prompt, or a command that waits for cloud-init itself, such as `cloud-init status --wait` inside `runcmd`.
> Symptom: `cloud-final.service` has `TimeoutSec=0`, so it never times out; the instance looks booted but `cloud-init status` stays at running, and the documentation lists "a command in `bootcmd` or `runcmd` that never completes (e.g., running `cloud-init status --wait` will deadlock)".
> Fix: start long-running services as systemd units and exit; for waiting on cloud-init from outside, order a unit `After=cloud-init.target` (cloud-init 26.2 `systemd/cloud-final.service`; debugging and wait-for-cloud-init documentation).

> [!warning] Writing to `/tmp` early in boot
> Trigger: `bootcmd` or an early script that writes to `/tmp`.
> Symptom: the file disappears because early boot races `systemd-tmpfiles-clean`.
> Fix: write under `/run/<dir>` as the cloud-init documentation instructs (LP bug 1707222, cited in the `runcmd` and `bootcmd` module descriptions).

> [!warning] A golden image that remembers its first boot
> Trigger: capturing an image from an instance that already ran cloud-init, then launching clones.
> Symptom: with the default `check` behaviour a new instance ID resets the semaphores, which is correct; with `manual_cache_clean: true` and no `cloud-init clean`, the clones treat the boot as a later boot of the original, run no per-instance configuration, and do not rotate SSH host keys.
> Fix: run `cloud-init clean` before capturing, and leave `manual_cache_clean` at its default unless you control the instance ID (cloud-init first-boot documentation).

> [!warning] Putting secrets in user data
> Trigger: tokens, passwords, or private keys embedded in the script or cloud-config.
> Symptom: the blob is served by the metadata service to any process on the instance that can reach the address (on EC2 `169.254.169.254`, where token-less IMDSv1 is still accepted unless the AMI, the account-level default, or the launch settings require IMDSv2), cloud-init keeps it on disk as `/var/lib/cloud/instance/user-data.txt` (raw) and `user-data.txt.i` (processed), both mode 0600, and any `set -x` in the script copies expanded secrets into `cloud-init-output.log`.
> Fix: pass an identifier only and fetch the secret at runtime with the instance's role credentials; disable `set -x` around secret use (cloud-init EC2 datasource docs; AWS "Configure the instance metadata options" page, retrieved 2026-11-28; cloud-init 26.2 `stages.py` `_store_rawdata` and `_store_processeddata` and the `helpers.py` path table).

> [!warning] Over the size limit, or a startup script from a weaker bucket
> Trigger: a script that grows past 16 KB on EC2, 64 KB on Azure, or 256 KB on GCE; or a GCE `startup-script-url` pointing at a bucket that more principals can write than can edit instance metadata.
> Symptom: the launch call is rejected; or, for the bucket, anyone who can overwrite the object gets root on the next reboot with the instance's service-account permissions, which the Compute Engine page names as a privilege-escalation risk.
> Fix: keep user data to a bootstrap that downloads a pinned, checksummed artifact, use gzip content or `#include` where the platform allows it, and restrict write access on the source object (provider pages retrieved 2026-11-28).

## Security and robustness

- User data runs as root, on every instance, before most of your controls exist; treat the blob as production code with review, version control, and a diff on every change.
- Treat every URL in an `#include`, `#include-once`, `startup-script-url`, or a `curl | sh` line as code that you execute as root; pin versions and verify a checksum or signature on the artifact, not on the transport alone.
- The metadata service is reachable from every process on the instance; require IMDSv2 on EC2, where IMDSv1 stays accepted unless the AMI, the account default, or the launch settings say otherwise, and keep secrets out of the blob (AWS "Configure the instance metadata options" page, retrieved 2026-11-28).
- Jinja templating renders instance data into the script; keep sensitive keys out of templates, since cloud-init separates sensitive instance data so that only root can read it and a non-root reader gets redacted data (cloud-init 26.2 instance-data documentation, `explanation/instancedata.rst`).
- Make every script idempotent: guard each step with a check of the state it creates, because the cloud may run it once and retries by a human may run it again.
- Bound every wait and every network call; a `curl` without `--max-time` inside a script under `TimeoutSec=0` can hold the stage forever.
- Log to a file you own, with `set -x` off around secrets, and print one final line such as `first-boot ok` so a harness can grep for it.
- Gate on exit codes, not on "cloud-init finished": run `cloud-init status --wait` and treat 1 and 2 as failures, since status 2 exists because a "done" state once hid errors (return-codes documentation).
- Validate cloud-config with `cloud-init schema --annotate` before launch: at boot cloud-init validates with `strict=False`, so a bad key or value only logs a warning, "failed schema validation! You may run 'sudo cloud-init schema --system' to check the details", and the boot goes on (`main.py` and `validate_cloudconfig_schema` in `config/schema.py`, release 26.2).

## The principal's view

Decide first what belongs in the image and what belongs at first boot.
The image holds what is the same on every instance and slow to produce: packages, the runtime, the agent, hardening.
First boot holds only what differs per instance and is cheap: identity, network, hostname, the pointer to configuration, and a call to fetch it.

The trade-off is iteration speed against reproducibility.
User data lets you change behaviour without building an image, at the cost that the result depends on the network, on mirrors, and on the order of modules at the moment of launch; an image build moves that variance into CI where failures are visible and cheap.
Name the downside explicitly: a fleet configured by large user data is a fleet whose members can differ in ways nobody recorded, and whose failures appear as instances that are up but unconfigured.

Use cloud-config for declarative things that cloud-init already has modules for (users, SSH keys, packages, `write_files`), because the schema validates them and the module frequency is defined.
Use a user script only as a thin bootstrap that installs a systemd unit or fetches a pinned bundle and exits, and write it in a shell you name on line 1.
Use a configuration-management tool or a baked image when the logic needs retries, ordering across hosts, drift correction, or secrets, and use a language other than shell when the script exceeds a screen.

Operationally, make readiness an explicit signal that something outside the instance can see, such as a load balancer health check that passes only after your marker exists, and not an inference from "the VM is running".
Monitor `cloud-init status --long` for `recoverable_errors`, since it is the only place a swallowed script failure becomes visible.
For development environments built the same way, see [[Ephemeral-Cloud-Development-Environments]].

## Interview questions

> [!question] L5: What does cloud-init do with a user-data blob that starts with `#!/bin/bash`?
>
> > [!success]- Answer
> > It types the blob as `text/x-shellscript` from its first bytes.
> > The shell-script handler writes it into the instance's `scripts` directory with mode 0700.
> > The `scripts_user` module runs the directory in sorted order in the final stage, by direct `execve`, as root.
> > Output goes to `/var/log/cloud-init-output.log` and the console.
> >
> > Follow-up: What changes if the same text is sent as a part with the declared type `text/x-shellscript` but without a `#!` line?

> [!question] L5: Predict the output of a cloud-config with `runcmd: [false, "echo after"]`, and the exit status of `cloud-init status` afterwards.
>
> > [!success]- Answer
> > The generated file is `#!/bin/sh`, `false`, `echo after`, with no `set -e`.
> > It prints `after` and exits 0, because the status is that of the last command.
> > `scripts_user` therefore sees success, and `cloud-init status` exits 0 unless something else failed.
> > Lab tests 6 and 9 model this.
> >
> > Follow-up: How does the answer change if the list is `["echo before", false]`?

> [!question] L5: Where do you look when a user-data script did nothing?
>
> > [!success]- Answer
> > Start with `cloud-init status --long` for `errors` and `recoverable_errors`.
> > Then read `/var/log/cloud-init-output.log` for the script's own output and `/var/log/cloud-init.log` for "Unhandled" warnings and `Runparts` failures.
> > Check `/run/cloud-init/ds-identify.log` if cloud-init never ran.
> >
> > Follow-up: Which file proves the script was written to disk but not run?

> [!question] L6: Debug this user data, which works from a terminal and fails under cloud-init with `Runparts: 1 failures (...) in 1 attempted commands`.
>
> ```
> (empty first line)
> #!/bin/bash
> set -e
> apt-get update
> ```
>
> > [!success]- Answer
> > The typing step uses `lstrip`, so the blob is typed as a script.
> > `runparts` then calls `execve` directly, and the kernel requires `#!` at byte 0, so it returns `ENOEXEC`.
> > A terminal runs the same file through the shell's `ENOEXEC` fallback (POSIX.1-2024 XCU 2.9.1.4), which hides the problem.
> > Remove the blank line; a boothook would have tolerated it because the boothook handler strips leading white space.
> >
> > Follow-up: What error would a `#!/bin/bash` followed by a carriage return give, and how does `dos2unix` interact with it?

> [!question] L6: Why is a failed `scripts_user` not retried when the instance reboots, and how do you get a retry?
>
> > [!success]- Answer
> > `Runners.run` creates the semaphore `instance/sem/config_scripts_user` before it calls the module, and `clear_on_fail` is not set.
> > So an exception inside the module leaves the semaphore in place, and the next boot reports "already ran".
> > Retry inside the script, make it idempotent, or use a per-boot script (`text/x-shellscript-per-boot`) that checks its own success marker.
> > On a test instance `cloud-init clean --logs --reboot` resets the state.
> >
> > Follow-up: Does `cloud-init-per once` retry a failed command, and why not?

> [!question] L6: Explain and fix a `runcmd` item `[[ -f /etc/foo ]] && echo yes` that works on one distribution and fails on Ubuntu.
>
> > [!success]- Answer
> > `runcmd` strings are interpreted by `/bin/sh`, and `sh` is dash on Debian and Ubuntu and has no `[[`.
> > The item fails alone, and because there is no `set -e` the rest of the list still runs.
> > Use `[ -f /etc/foo ] && echo yes`, or put the logic in a script that starts with `#!/bin/bash`.
> >
> > Follow-up: Which POSIX.1-2024 section requires a shell to fall back to `sh` when `execve` returns `ENOEXEC`, and why does cloud-init not benefit from it?

> [!question] L7+: Design the first-boot path for a fleet of 5,000 instances that need a 40 KB configuration and a database password.
>
> > [!success]- Answer
> > Put nothing large or secret in user data, because the platform limits are 16 KB, 64 KB, and 256 KB and the blob is readable from the metadata service.
> > Bake the runtime into an image, and let a small cloud-config or script fetch a pinned, checksummed bundle by version.
> > Fetch the password at runtime from a secret manager with the instance role, and require IMDSv2.
> > Write a success marker last, expose it as a health check, and alarm on `cloud-init status` exit 1 or 2.
> > Test the same blob with NoCloud and the same image in CI.
> >
> > Follow-up: What breaks if the artifact host is down at 5,000 simultaneous boots, and how do you bound that?

> [!question] L7+: What are the security consequences of `manual_cache_clean: true`, and how would an attacker use a NoCloud seed?
>
> > [!success]- Answer
> > With `check` (the default), cloud-init treats a different instance ID as a new instance and re-runs per-instance configuration.
> > The documentation records that an attacker who can present a datasource with a different instance ID can reset a device with their own configuration (bug 1879530).
> > `trust` removes that, but then a captured image without `cloud-init clean` never sees a first boot and does not rotate SSH host keys.
> > Choose per environment: trust for appliances with an untrusted seed source, check for cloud images, and always clean before capture.
> >
> > Follow-up: How would you detect that a fleet booted from a captured image has duplicated SSH host keys?

> [!question] L7+: Compare EC2 user data, a GCE startup script, and Azure custom data as first-boot mechanisms, and say which gives you "run every boot".
>
> > [!success]- Answer
> > EC2 runs user-data scripts and cloud-init directives only during the first-launch boot cycle by default, with a 16 KB limit; every-boot behaviour needs a per-boot configuration (AWS user guide).
> > On GCE the guest agent reads the `startup-script` from metadata, and Compute Engine copies it to the VM, sets run permission, and runs it as root when the VM boots, in the order `startup-script` then `startup-script-url` on each boot after the initial boot, with a 256 KB limit and `startup-script-url` for larger or Cloud Storage scripts; it can be rerun with `google_metadata_script_runner startup` (Compute Engine page).
> > Azure custom data is consumed once at provisioning by cloud-init or the Linux agent, with a 64 KB limit, and a script error is not a provisioning failure (Microsoft Learn).
> > Only GCE gives per-boot semantics natively; on cloud-init platforms use `text/x-shellscript-per-boot` or `bootcmd`.
> >
> > Follow-up: On GCE, can cloud-init and the guest agent both run scripts at the same boot, and in what order is that decided?

## Related

Prerequisites: [[gcloud-Scripting]]
Next: [[Ephemeral-Cloud-Development-Environments]]
See also: [[AWS-CLI-Scripting]], [[Entrypoint-Script-Patterns]], [[Waiting-for-Dependencies]], [[Probes-and-Init-Containers]], [[Untrusted-Input-in-CI]], [[PID-1-and-Signal-Forwarding]]

## Further reading

- cloud-init boot stages (`doc/rtd/explanation/boot.rst`): the authoritative statement of what runs in which stage and which systemd unit.
- cloud-init user-data formats (`doc/rtd/explanation/format/`): every header and content type, and the per-boot and per-once MIME types.
- cloud-init `cloudinit/handlers/__init__.py` and `cloudinit/user_data.py`: the typing rules, line for line.
- cloud-init `cloudinit/subp.py` (`runparts`) and `cloudinit/helpers.py` (`Runners.run`): how scripts are executed and why a failure is not retried.
- cloud-init `tools/cloud-init-per`: an 80-line shell script that shows the semaphore pattern and its failure semantics.
- POSIX.1-2024 XCU 2.1 and 2.9.1.4 (`https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html`): what the standard leaves unspecified about `#!` and what it requires on `ENOEXEC`.
- Linux `fs/binfmt_script.c` and `include/uapi/linux/binfmts.h`: the kernel's `#!` parser and the 256-byte buffer.
- AWS EC2 user guide, "Run commands when you launch an EC2 instance with user data input": the 16 KB limit and the first-launch-only default.
- Google Compute Engine, "Use startup scripts on Linux VMs": the guest-agent model, order of execution, and the Cloud Storage risk note.
- Microsoft Learn, "Custom data and Azure Virtual Machines": the 64 KB limit and how custom data reaches cloud-init.
