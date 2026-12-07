---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tsort.html"
  - "https://github.com/torvalds/linux/blob/master/init/initramfs.c"
  - "https://github.com/torvalds/linux/blob/master/init/initramfs_internal.h"
  - "https://github.com/torvalds/linux/blob/master/init/main.c"
  - "https://github.com/torvalds/linux/blob/master/init/do_mounts.c"
  - "https://github.com/torvalds/linux/blob/master/init/do_mounts_initrd.c"
  - "https://github.com/torvalds/linux/blob/master/init/Kconfig"
  - "https://github.com/torvalds/linux/blob/master/usr/default_cpio_list"
  - "https://github.com/torvalds/linux/blob/master/fs/namespace.c"
  - "https://github.com/torvalds/linux/blob/master/kernel/exit.c"
  - "https://github.com/torvalds/linux/blob/master/kernel/signal.c"
  - "https://github.com/torvalds/linux/blob/master/lib/cmdline.c"
  - "https://github.com/torvalds/linux/blob/master/arch/x86/include/asm/setup.h"
  - "https://github.com/torvalds/linux/blob/master/Documentation/filesystems/ramfs-rootfs-initramfs.rst"
  - "https://github.com/torvalds/linux/blob/master/Documentation/driver-api/early-userspace/buffer-format.rst"
  - "https://github.com/torvalds/linux/blob/master/Documentation/admin-guide/initrd.rst"
  - "https://github.com/torvalds/linux/blob/master/Documentation/admin-guide/bootconfig.rst"
  - "https://github.com/torvalds/linux/blob/master/Documentation/admin-guide/kernel-parameters.txt"
  - "https://github.com/torvalds/linux/blob/master/Documentation/arch/x86/microcode.rst"
  - "https://api.github.com/repos/torvalds/linux/commits/7416634fd6f1"
  - "https://github.com/util-linux/util-linux/blob/master/sys-utils/switch_root.c"
  - "https://github.com/mirror/busybox/blob/master/util-linux/switch_root.c"
  - "https://git.kernel.org/pub/scm/libs/klibc/klibc.git/tree/usr/kinit/run-init/runinitlib.c"
  - "https://github.com/torvalds/linux/blob/master/mm/shmem.c"
  - "https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/init"
  - "https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/scripts/functions"
  - "https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/scripts/local"
  - "https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/hook-functions"
  - "https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/mkinitramfs"
  - "https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/initramfs-tools.7"
  - "https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/initramfs.conf.5"
  - "https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/lsinitramfs"
  - "https://github.com/dracut-ng/dracut-ng/blob/main/modules.d/80base/init.sh"
  - "https://github.com/dracut-ng/dracut-ng/blob/main/modules.d/80base/dracut-lib.sh"
  - "https://github.com/dracut-ng/dracut-ng/blob/main/man/dracut.cmdline.7.adoc"
  - "https://github.com/dracut-ng/dracut-ng/blob/main/man/dracut.bootup.7.adoc"
  - "https://github.com/dracut-ng/dracut-ng/blob/main/man/dracut.modules.7.adoc"
  - "https://github.com/systemd/systemd/blob/main/docs/INITRD_INTERFACE.md"
  - "https://github.com/systemd/systemd/blob/main/src/shared/switch-root.c"
  - "https://man7.org/linux/man-pages/man2/pivot_root.2.html"
  - "https://man7.org/linux/man-pages/man4/initrd.4.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2016-4484"
  - "http://hmarco.org/bugs/CVE-2016-4484/CVE-2016-4484_cryptsetup_initrd_shell.html"
  - "https://github.com/torvalds/linux/blob/master/arch/arm64/include/uapi/asm/setup.h"
  - "https://api.github.com/repos/torvalds/linux/commits/313c47f4fe4d"
  - "https://api.github.com/repos/torvalds/linux/commits/c84bb79f70c6"
  - "https://api.github.com/repos/torvalds/linux/compare/v7.0-rc1...313c47f4fe4d"
  - "https://github.com/systemd/systemd/blob/main/man/bootup.xml"
---

# initramfs and Boot Scripts

> [!summary] Claim
> The initramfs is a cpio archive the kernel unpacks into a RAM-backed root and runs `/init` from as PID 1 - usually a POSIX shell script that must find and mount the real root, hand the virtual mounts over, and `exec` the real init, because the kernel does none of that for it and panics if `/init` ever exits.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the kernel unpacks every `newc` cpio member of the initrd buffer into `rootfs` (a tmpfs, or ramfs) in `populate_rootfs`, then `kernel_init` execs `/init` (or `rdinit=`) as PID 1 (`(linux v7.4-rc4 init/initramfs.c, unpack_to_rootfs)`, `(linux v7.4-rc4 init/main.c, kernel_init)`).
- Rule: `/init` must never exit and must end in `exec` of the real init after moving or leaving behind the initramfs, because PID 1 exiting is `Kernel panic - not syncing: Attempted to kill init!` (`(linux v7.4-rc4 kernel/exit.c, do_exit)`, measured).
- Trap: boot scripts treat the kernel command line as shell words with `for x in $(cat /proc/cmdline)`, but the kernel tokenizes quotes itself, so `foo="a b"` is two words to the script and one `foo=a b` environment variable to init (`(linux v7.4-rc4 lib/cmdline.c, next_arg)`, `(POSIX.1-2024 XCU 2.6.5)`, lab).
- Portability fact: `pivot_root` fails with `EINVAL` from the initramfs root on kernels before the 7.0 `nullfs` change, which is why `switch_root` (move mount, `chroot`, delete the old tree) exists; the shell inside is usually BusyBox ash or klibc dash, and a bash-only `/init` fails with `error -2` (measured, `(man7 pivot_root(2))`).
- When not to use it: an initramfs script is the wrong place for anything that needs retries, parsing, or tests beyond bring-up; do it in a static binary, in systemd units inside the initrd, or avoid the initramfs entirely with built-in drivers and `root=`.

## Mental model

```mermaid
flowchart LR
  BL["Bootloader<br/>loads kernel and initrd image<br/>passes the command line"] --> K["Kernel start_kernel<br/>parse_args: init=, rdinit=, root=<br/>unknown name=value to init env"]
  K --> U["rootfs_initcall populate_rootfs<br/>unpack_to_rootfs into rootfs<br/>tmpfs or ramfs"]
  U --> Q{"kernel_init_freeable<br/>/init (or rdinit=) accessible?"}
  Q -- "no" --> L["prepare_namespace<br/>root=, rootwait, mount_root,<br/>pivot_root"]
  Q -- "yes" --> I["run_init_process /init<br/>PID 1 is a shell script"]
  I --> S["early userspace stages<br/>mount proc sys dev, load modules,<br/>wait for root, fsck, mount it"]
  S --> H["handoff<br/>move or keep /proc /sys /dev /run<br/>switch_root or pivot_root"]
  H --> R["exec real init<br/>same PID 1 and same process"]
  L --> R
  I -. "exits or crashes" .-> P["panic: Attempted to kill init"]
```

The bootloader hands the kernel one memory buffer (the initrd) plus a command line, and the kernel parses the command line before any user space exists, keeping unknown `name=value` words for init's environment.
`populate_rootfs` unpacks the buffer (built-in archive first, then the external one) into `rootfs`, and `kernel_init_freeable` waits for that unpack, opens `/dev/console` from it, and checks whether `/init` is executable.
If it is, the kernel `execve`s it as PID 1 and is finished with boot policy: the script mounts what it needs, waits for the root device, mounts it, and replaces itself with the real init, so the process that was `/init` becomes systemd or another init without ever changing PID.
If `/init` is absent the kernel falls back to its own `prepare_namespace` path, and if `/init` exists but dies, there is no fallback and the machine panics.

## How it works

### Where the archive comes from

The boot loader or firmware puts an initrd image in memory, or the kernel carries one built in (`CONFIG_INITRAMFS_SOURCE`, a directory, a list file, or an existing archive; `(linux Documentation/filesystems/ramfs-rootfs-initramfs.rst)`).
`unpack_initramfs` unpacks the built-in archive first and panics if that fails, then unpacks the external buffer (`initrd_start` to `initrd_end`) over it unless `CONFIG_INITRAMFS_FORCE` is set (`(linux v7.4-rc4 init/initramfs.c, unpack_initramfs)`).
Files in the external archive overwrite conflicting files from the built-in one (`(linux Documentation/filesystems/ramfs-rootfs-initramfs.rst)`).
The kernel logs `Unpacking initramfs...` before (or `Trying to unpack rootfs image as initramfs...` when `CONFIG_BLK_DEV_RAM` is set, `(linux v7.4-rc4 init/initramfs.c, unpack_initramfs)`) and `Freeing initrd memory: 640K` after (measured below), and frees the compressed buffer unless `retain_initrd` is on the command line, in which case the whole buffer stays readable as `/sys/firmware/initrd` (`(linux v7.4-rc4 init/initramfs.c, do_populate_rootfs)`, measured).
The unpack is scheduled asynchronously (`initramfs_async=` defaults to 1) so it overlaps device probing, and `wait_for_initramfs()` blocks `kernel_init_freeable` until it finishes before `/dev/console` is opened (`(linux v7.4-rc4 init/initramfs.c, populate_rootfs)`, `(linux Documentation/admin-guide/kernel-parameters.txt)`).

### The newc format and the buffer grammar

The buffer is not one archive but a sequence: `initramfs := ("\0" | cpio_archive | cpio_compressed_archive)*`, where each compressed archive is gzip, bzip2, lzma, xz, lzo, lz4 or zstd (`(linux Documentation/driver-api/early-userspace/buffer-format.rst)`).
Each member is a 110-byte header (the 6-byte magic `070701`, or `070702` when a checksum is present, then thirteen fields of 8 ASCII hex digits), the name with its NUL, padding to 4 bytes, the data, and padding to 4 bytes again.

| Field (after magic) | Meaning | What the kernel does with it |
|---|---|---|
| `c_ino`, `c_maj`, `c_min` | identity of the file | only used to detect hard links when `c_nlink` is 2 or more |
| `c_mode` | `st_mode`, type and permission bits | applied with an explicit chmod, so the creator's umask is irrelevant |
| `c_uid`, `c_gid` | owner | applied with chown |
| `c_mtime` | modification time | ignored unless `CONFIG_INITRAMFS_PRESERVE_MTIME` |
| `c_filesize` | data length | symlink target length for a symlink |
| `c_rmaj`, `c_rmin` | device number | used for device nodes |
| `c_namesize` | name length including the NUL | must be 1 to `PATH_MAX`, else the member is skipped |
| `c_chksum` | byte sum of the data for `070702` | compared after the copy: `bad data checksum` |

The padding rule is the kernel macro `N_ALIGN(len) = ((len + 1) & ~3) + 2`, which with the 110-byte header (110 is 2 mod 4) means data starts at `110 + N_ALIGN(namesize)` from the header (`(linux v7.4-rc4 init/initramfs.c, N_ALIGN and do_header)`).
The end marker is a member named `TRAILER!!!` with size 0, and it is optional but not ignored: it resets the hard-link table, which is what makes independently generated archives safe to concatenate (`(linux Documentation/driver-api/early-userspace/buffer-format.rst)`).
A member that is a hard link (`c_nlink` of 2 or more and a known inode triple) becomes a link to the first instance, and data may be attached to any instance, later data overwriting earlier.

`unpack_to_rootfs` drives a state machine over that grammar (`(linux v7.4-rc4 init/initramfs.c, unpack_to_rootfs)`).
At a 4-aligned offset, an ASCII `0` byte (the first character of the `070701` magic) starts a cpio member and any NUL byte is skipped as padding, which is how the zero fill between an uncompressed early archive and a compressed one is tolerated.
Any other first byte is handed to `decompress_method`, which recognises a compressed stream by magic; if none is configured the log says `compression method %s not configured`, and if none matches the error is `invalid magic at start of compressed archive`.
`error()` keeps only the first message, so the first fault is the one reported: `no cpio magic`, `incorrect cpio method used: use -H newc option` for the old `070707` format, `damaged header`, `malformed archive`, `broken padding`, `junk at the end of compressed archive`, `bad data checksum`, `write error`.
Two behaviours are silent and matter in practice.
A member whose name is longer than `PATH_MAX` is skipped, and a regular file whose parent directory does not exist is not created, because `filp_open` fails and `do_name` simply moves on; the kernel never creates missing parents, which is why the kernel documentation warns that `find -depth` produces a broken archive and why `mkinitramfs` emits every parent directory before its children (`(linux Documentation/filesystems/ramfs-rootfs-initramfs.rst)`, `(initramfs-tools mkinitramfs, add_directories)`).
If the external buffer fails to unpack and the kernel was built with `CONFIG_BLK_DEV_RAM`, it assumes the buffer is a legacy initrd image and prints `rootfs image is not initramfs (...); looks like an initrd`; without it the message is `Initramfs unpacking failed` (`(linux v7.4-rc4 init/initramfs.c, populate_initrd_image)`).

Real images exploit the grammar.
`mkinitramfs` writes the early (microcode) archive first, then an uncompressed cpio of the already-compressed `.zst` and `.xz` module files, then the compressed main cpio, all concatenated (`(initramfs-tools mkinitramfs, build_initrd_with_cpio)`).
The x86 microcode loader requires its part to be an uncompressed cpio at the front of the image under `kernel/x86/microcode/GenuineIntel.bin` or `AuthenticAMD.bin` (`(linux Documentation/arch/x86/microcode.rst)`).
A bootconfig is appended after the whole image as `[initrd][bootconfig][padding][size(le32)][checksum(le32)][#BOOTCONFIG\n]` (`(linux Documentation/admin-guide/bootconfig.rst)`).
The consequence is that ordinary extraction tools see only the first segment: on macOS, `/usr/bin/cpio -t` and `bsdtar -tf` list only `/early-marker` from the concatenated test image of this note (measured 2026-11-28), which is why distributions ship `lsinitramfs`, `unmkinitramfs` and `lsinitrd` (`(initramfs-tools lsinitramfs)`).

### rootfs: tmpfs, ramfs and, since 7.0, nullfs

`rootfs` is the filesystem the archive is unpacked into.
`init_rootfs` picks tmpfs when `CONFIG_TMPFS` is set and there is no `root=` and no `rootfstype=`, or when `rootfstype=` contains `tmpfs`; otherwise it is ramfs (`(linux v7.4-rc4 init/do_mounts.c, init_rootfs)`).
ramfs has no size limit and cannot swap, so the kernel documentation says only root should write to it, and tmpfs adds a size limit and swap (`(linux Documentation/filesystems/ramfs-rootfs-initramfs.rst)`).
On the measured 6.18 kernel the mount table shows exactly this: `1 1 0:2 / / rw - rootfs rootfs rw,size=237040k,nr_inodes=59260,inode64` under `-m 512`, and `stat -f -c %T /` prints `tmpfs`.

That mount is the root of the whole mount tree on kernels before 7.0, and this is the root of the `pivot_root` problem: `pivot_root(2)` returns `EINVAL` when the current root is on the rootfs mount, and the man page says the initial ramfs cannot be pivoted (`(man7 pivot_root(2))`).
Measured on the 6.18.60 kernel: `pivot_root . oldroot` from the initramfs printed `pivot_root: : Invalid argument` and exit status 1.
The 7.0 merge window added an immutable `nullfs` as the true root with the mutable rootfs mounted on top of it, so `chdir(new); pivot_root(".", "."); umount2(".", MNT_DETACH)` works from the initramfs.
The series as posted was opt-in through a `nullfs_rootfs` command line option (`(linux commit 7416634fd6f1 cover text)`, 2026-01-12).
Two days later the commit `fs: use nullfs unconditionally as the real rootfs` (`313c47f4fe4d`, 2026-01-14) removed that option, and both reached mainline together in the merge of tag `vfs-7.0-rc1.nullfs` (`c84bb79f70c6`, 2026-02-09), so the opt-in never shipped in a release: v7.0-rc1 and every later kernel always use nullfs (GitHub compare `v7.0-rc1...313c47f4fe4d` shows the commit as an ancestor of the tag).
At v7.4-rc4 `init_mount_tree` always mounts rootfs on nullfs and `nullfs_rootfs` no longer appears in `init/main.c` or `kernel-parameters.txt` (`(linux v7.4-rc4 fs/namespace.c, init_mount_tree)`).
The cover text states the intent: userspace can also keep the initramfs by `pivot_root(".", "/initramfs")` instead of unmounting it, and systemd already tries `pivot_root` first and falls back to `MS_MOVE` (`(linux commit 7416634fd6f1)`, `(systemd src/shared/switch-root.c, switch_root)`).
Only the kernel 6.18 behaviour is measured here; the 7.x behaviour is read from source and commit text (as of 2026-11).

### Finding and running `/init`

After `wait_for_initramfs()` and `console_on_rootfs()`, `kernel_init_freeable` tests `init_eaccess(ramdisk_execute_command)`.
`console_on_rootfs` opens `/dev/console` as descriptors 0, 1 and 2, and logs `Warning: unable to open an initial console.` if the node is missing.
The kernel's default built-in archive supplies `/dev`, a `/dev/console` character node (5,1) and `/root` (`(linux usr/default_cpio_list)`), and the built-in archive is unpacked before the external one, which is why the measured images, whose archives contain no `/dev/console`, still had a console and a `/root` directory.
With a custom `CONFIG_INITRAMFS_SOURCE` the node must come from your own list.
`ramdisk_execute_command` defaults to `/init` and `rdinit=` replaces it; if the access check fails, the kernel logs `check access for rdinit=%s failed: %i, ignoring` when `rdinit=` was given, clears the command, and calls `prepare_namespace()`, which honours `rootdelay=`, `rootwait`, `root=` and `rootfstype=`, mounts the root, and pivots into it (`(linux v7.4-rc4 init/main.c, kernel_init_freeable)`, `(linux v7.4-rc4 init/do_mounts.c, prepare_namespace)`).
Measured with `rdinit=/nonexistent` and no `root=`: `check access for rdinit=/nonexistent failed: -2, ignoring`, then `Kernel panic - not syncing: VFS: Unable to mount root fs on "" or unknown-block(0,0)`.

`kernel_init` then tries candidates in a fixed order (`(linux v7.4-rc4 init/main.c, kernel_init)`).
First `ramdisk_execute_command`; if that `execve` fails the kernel logs `Failed to execute %s (error %d)` and carries on.
Then `init=` (and a failure there panics with `Requested init %s failed`), then `CONFIG_DEFAULT_INIT` if set, then `/sbin/init`, `/etc/init`, `/bin/init` and `/bin/sh` in that order, and finally `No working init found.  Try passing init= option to kernel.`
Measured with an `/init` whose shebang is `#!/bin/bash` on an image that has only BusyBox: `Failed to execute /init (error -2)`, then `Run /sbin/init`, `/etc/init`, `/bin/init` and `Run /bin/sh as init process`, and the machine sat at a `~ #` shell prompt as PID 1.
`error -2` is `ENOENT` for the missing interpreter, not for `/init` itself, a classic misdiagnosis.

The arguments and environment of init come from the command line (`(linux v7.4-rc4 init/main.c, unknown_bootoption)`).
`argv[0]` is the init path, a bare unknown word becomes `argv[1..]`, an unknown `name=value` word becomes an environment string, words after a literal `--` are passed to init as arguments, `HOME=/` and `TERM=linux` are always in the environment, and at most `CONFIG_INIT_ENV_ARG_LIMIT` (default 32) of each are kept, past which `start_kernel` panics with `Too many boot %s vars` (`(linux v7.4-rc4 init/Kconfig)`, `(linux v7.4-rc4 init/main.c, start_kernel)`).
Words that look like module parameters (they contain a `.`) and the bootloader markers `BOOT_IMAGE=` and `kexec` are not passed on, and `init=` or `rdinit=` discards any argument seen before it (the historical `auto` workaround).
Measured with `console=ttyAMA0 rdinit=/init foo="a b" x=1 bar -- extra1 extra2`:

```text
[    0.000000] Unknown kernel command line parameters "bar foo=a b x=1", will be passed to user space.
[    0.102002] Run /init as init process
== lab init: pid=1 args=<bar extra1 extra2>
== cmdline: console=ttyAMA0 rdinit=/init foo="a b" x=1 bar -- extra1 extra2
== env: HOME=/|foo=a b|x=1|TERM=linux|
```

The quotes in `foo="a b"` were consumed by the kernel's tokenizer: `next_arg` toggles an in-quote flag on every `"`, does not split inside it, strips a quote that opens a word or a value together with the matching closing quote, and `repair_env_string` restores the `=` (`(linux v7.4-rc4 lib/cmdline.c, next_arg)`, `(linux v7.4-rc4 init/main.c, repair_env_string)`).
`/proc/cmdline` keeps the raw string, quotes included, which is exactly the mismatch the shell code below has to live with.
`COMMAND_LINE_SIZE` is 2048 on x86 and arm64 (`(linux arch/x86/include/asm/setup.h)`, `(linux arch/arm64/include/uapi/asm/setup.h)`).

### PID 1 rules the script lives under

PID 1 is special in three ways that show up in boot scripts.
When the last thread of the global init exits, `do_exit` panics: `Attempted to kill init! exitcode=0x%08x` (`(linux v7.4-rc4 kernel/exit.c, do_exit)`); measured with BusyBox ash running `. /conf/arch.conf` on a missing file, it printed `/init: .: line 5: can't open '/conf/arch.conf': No such file or directory`, and the kernel panicked with `exitcode=0x00000200`, which is exit status 2 shifted left by 8.
That is POSIX behaviour, not a BusyBox quirk: a non-interactive shell aborts when `.` cannot find a readable file (`(POSIX.1-2024 XCU 2.15, dot)`), and bash outside POSIX mode and native zsh are the exceptions that carry on (lab).
Signals whose handler is the default are discarded for a `SIGNAL_UNKILLABLE` task, and `SIGKILL` and `SIGSTOP` cannot be sent to the global init at all (`(linux v7.4-rc4 kernel/signal.c, sig_task_ignored)`), so a shell as PID 1 cannot be killed by accident, and equally nothing reaps its children unless it `wait`s; see [[PID-1-and-Signal-Forwarding]] and [[Zombies-and-Orphans]].
Finally, the handoff must be an `exec`, never a child process: the real init has to be PID 1, and BusyBox `switch_root` refuses to run when `getpid() != 1` (`(busybox util-linux/switch_root.c, switch_root_main)`); see [[The-exec-Builtin]].

### What the script does: the initramfs-tools `init`

Debian and Ubuntu's `init` is a `#!/bin/sh` script, and its first lines say why portability matters: "Default PATH differs between shells, and is not automatically exported by klibc dash" (`(initramfs-tools init)`).
Its flow is a fixed sequence of stages with `break=` hooks between them (`(initramfs-tools init)`):

1. `export PATH`, create `/dev /root /sys /proc /tmp`, mount `sysfs` and `proc` with `nodev,noexec,nosuid`.
2. Read `/proc/cmdline` once for `quiet`, mount `devtmpfs` on `/dev`, create `/dev/fd` and `/dev/std*` symlinks, mount `devpts`.
3. Source `/conf/arch.conf`, `/conf/initramfs.conf` and `/conf/conf.d/*`, source `/scripts/functions`, and parse the command line a second time into `init`, `ROOT`, `ROOTFLAGS`, `ROOTFSTYPE`, `ROOTDELAY`, `break`, `panic`, `resume`, `ro` and `rw`, `debug`, `BOOT`, `IP`, `BOOTIF`, `fastboot`, `forcefsck`.
4. Mount a `tmpfs` on `/run` (default size `10%`), then run stage `init-top`, load modules from `/conf/modules`, sleep `ROOTDELAY`, run `init-premount`.
5. Source `/scripts/local`, `/scripts/nfs` and `/scripts/${BOOT}`, call `mount_top`, `mount_premount`, `mountroot`, which waits for the device, fscks it and mounts it on `/root`, then optionally mounts `/usr` from the new root's `fstab`.
6. Run `init-bottom`, move `/run` into the new root, validate that the requested `init` exists with `run-init -n`, and fall back through `/sbin/init /etc/init /bin/init /bin/sh` if it does not, exactly the kernel's own list.
7. `unset` the boot variables so they do not leak into the real init's environment, `mount -n -o move` `/sys` and `/proc` into the new root, and `exec run-init` with the new root's `/dev/console` as stdio.

The stages are directories of scripts, and the ordering mechanism is the instructive part (`(initramfs-tools hook-functions, get_prereq_pairs and cache_run_scripts)`, `(initramfs-tools initramfs-tools.7)`).
Each boot script answers `prereqs` on its first argument with the names of scripts in the same directory that must run first.
At image build time `mkinitramfs` drops files whose names contain anything outside letters, digits, dot, underscore and hyphen, directories, non-executable files, and files that fail `sh -n`, builds one `p x` pair per prerequisite plus an `x x` pair per script, runs the result through `tsort` (POSIX.1-2024 `tsort`, which writes a total order consistent with the pairs and leaves the order of unrelated items unspecified), and writes a generated shell fragment `ORDER` into the directory.
That fragment contains, for each script, the line `/scripts/STAGE/NAME "$@"` followed by `[ -e /conf/param.conf ] && . /conf/param.conf`, and at boot `run_scripts` is just `. "${initdir}/ORDER"`.
Two consequences follow.
The order is frozen into the image, so editing a script under `/usr/share/initramfs-tools` changes nothing until the image is rebuilt, and a script that is non-executable, misnamed or has a syntax error is dropped without an error unless the build is verbose.
Scripts run as child processes, so a variable a script sets dies with it; the only channel back to the init shell is `/conf/param.conf`, which `init` sources after every script, and which is why the file exists (`(initramfs-tools initramfs-tools.7, Boot parameters)`).
The lab reproduces exactly this machinery.

The `break=` mechanism is a plain `case` on a comma-wrapped string: `case ",${break?}," in *,$1,*)` then `panic "Spawning shell within the initramfs"`, with a bare `break` meaning `premount`; the phases are `top`, `modules`, `premount`, `mount`, `mountroot`, `bottom` and `init` (`(initramfs-tools scripts/functions, maybe_break)`, `(initramfs-tools initramfs-tools.7)`).
`panic()` is also the policy switch: a `panic=` argument disables the shell and instead reboots or waits forever, with the value mapped by a `case` over digits and dots (negative means reboot at once, zero or garbage means wait forever, a positive number is a delay before `reboot -f`), and without it `panic` spawns an interactive `sh` on the console (`(initramfs-tools scripts/functions, panic)`).
Root waiting is `local_device_setup`: poll `resolve_device` and `get_fstype` once a second for at least 30 seconds (`max(30, rootdelay)`), calling the `local-block` scripts each round, then drop to the panic shell (`(initramfs-tools scripts/local, local_device_setup)`).

### What the script does: dracut

dracut's `init.sh` is the same shape with different hook directories (`(dracut-ng modules.d/80base/init.sh)`, `(dracut-ng man/dracut.modules.7.adoc)`).
It mounts `/proc`, `/sys`, `/dev`, `/dev/pts`, `/dev/shm`, `/run`, installs `trap "emergency_shell Signal caught!" 0`, then sources hooks in order `cmdline`, `pre-udev`, starts `systemd-udevd`, runs `pre-trigger`, triggers udev, and enters the `initqueue` loop.
Each pass of that loop checks the `initqueue/finished` conditions, settles udev, and runs `initqueue`, `initqueue/settled` and, after two thirds of the budget, `initqueue/timeout` hooks; `rd.retry` defaults to 180 seconds and the loop is `RDRETRY * 2` iterations of a half-second sleep, after which it calls `emergency_shell "Could not boot."` (`(dracut-ng man/dracut.cmdline.7.adoc, rd.retry)`).
Then `pre-mount`, a `mount` loop that tries mount hooks up to 20 times and checks `usable_root`, `pre-pivot`, `cleanup`, a search for `init=` or `/sbin/init` in `$NEWROOT`, a sweep that unsets every exported variable except `root`, `PATH`, `HOME`, `TERM`, `PS4` and `RD_*` and then restores the environment saved at start in `/tmp/export.orig`, and finally `exec switch_root "$NEWROOT" "$INIT" $initargs` with `emergency_shell` as the only thing after a failed `exec`.
Debug switches are `rd.break[=hook]`, `rd.shell`, `rd.debug`, `rd.emergency=reboot,poweroff,halt` and `rd.cmdline=ask`; the hook names are the `rd.break` values (`cmdline`, `pre-udev`, `pre-trigger`, `initqueue`, `pre-mount`, `mount`, `pre-pivot`, `cleanup`), and a bare `rd.break` stops just before `switch_root` (`(dracut-ng modules.d/80base/init.sh)`).
`getcmdline` in `dracut-lib.sh` concatenates `/etc/cmdline`, `/etc/cmdline.d/*.conf`, `/proc/cmdline` and `/run/initramfs/cmdline.d/*.conf`, so the effective command line is a union, not `/proc/cmdline` alone.

When systemd runs inside the initrd the shell script is replaced by units.
systemd decides it is in an initrd if `/etc/initrd-release` exists, defaults to `initrd.target`, reads extra `rd.`-prefixed arguments, and switches root by `systemctl switch-root` (`(systemd docs/INITRD_INTERFACE.md)`, `(systemd man/bootup.xml)` for `initrd.target`); dracut documents the unit chain from `dracut-cmdline.service` through `sysroot.mount` and `initrd-switch-root.service` (`(dracut-ng man/dracut.bootup.7.adoc)`).
For the init-system side, see [[Init-Systems-SysV-and-systemd]] and [[systemd-Units-for-Scripts]]; for the log side, [[journald]]; for module loading and `dmesg`, [[Kernel-Modules-and-dmesg]].

### The handoff: `switch_root`, `run-init`, `pivot_root`

A process cannot unmount its own root or move the mount at `/`, and on pre-7.0 kernels `rootfs` could not be detached, so the portable recipe is: overmount `/` with the new root, `chroot` into it, and delete the old contents to free RAM (`(busybox util-linux/switch_root.c, header comment)`).
util-linux `switch_root` does this in order (`(util-linux sys-utils/switch_root.c, switchroot)`):

1. `stat` `/` and the new root; for each of `/dev`, `/proc`, `/sys`, `/run` that is a separate mount, `mount --move` it into the new root (and lazily unmount it if the new root already has its own mount there).
2. `chdir(newroot)`, open `/` as a descriptor, `mount(newroot, "/", NULL, MS_MOVE, NULL)`, `chroot(".")`, `chdir("/")`.
3. `fork`; the child checks with `fstatfs` that the old root is ramfs or tmpfs (`RAMFS_MAGIC` or `TMPFS_MAGIC`), and only then removes everything on the same `st_dev` recursively; the parent proceeds at once to `execv(init, initargs)`, so deletion races with early boot.

initramfs-tools calls whichever `run-init` the image carries, normally the klibc one, and the three implementations differ in ways that bite.
klibc `run-init` has no PID 1 check and does not require `/init` to exist: it `chdir`s into the new root, refuses unless that directory is on a different filesystem than `/` and `/` is ramfs or tmpfs, then (unless `-n`) deletes the old contents on the same device, does the `MS_MOVE` and `chroot`, drops capabilities named by `-d`, opens the console and `execv`s the init; `-p` skips the deletion and `-n` stops before the delete, the move and the `exec`, and then checks that the init is a regular executable file (`(klibc usr/kinit/run-init/runinitlib.c, run_init)`, `(klibc usr/kinit/run-init/run-init.c)`).
BusyBox `switch_root` (and its `run-init` applet, built from the same file) is stricter (`(busybox util-linux/switch_root.c, switch_root_main)`).
It refuses unless it is PID 1 (the check is skipped for the `-n` dry run), requires that `/init` exist as a regular file ("we're about to rm -rf /, so be REALLY SURE"), requires the old root to be ramfs or tmpfs, does not move `/proc` or `/sys` for you (the script must), deletes the old contents first and then does the `MS_MOVE` and `chroot`, and offers `run-init -n` as a dry run, which is how initramfs-tools validates `init` before committing (`(initramfs-tools init, validate_init)`).
Measured on 6.18 with BusyBox 1.37.0 `switch_root /newroot /sbin/init` from a tmpfs-backed initramfs, the second stage was still PID 1 and its first mountinfo line was `26 1 0:24 / / rw,relatime - tmpfs tmpfs rw,inode64`, a new mount id on top of the old root rather than `rootfs`.
systemd's own `switch_root()` attempts `pivot_root(".", ".")` plus `umount2(".", MNT_DETACH)` first and falls back to unmounting everything it can, `MS_MOVE`, `chroot` (`(systemd src/shared/switch-root.c, switch_root)`).

### The shell semantics the script depends on

Three POSIX rules do most of the damage in boot scripts.
Unquoted command substitution results are field split (`(POSIX.1-2024 XCU 2.6.5)`) and then, unless `set -f` is in effect, pathname expanded (`(POSIX.1-2024 XCU 2.6.6)`), so `for x in $(cat /proc/cmdline)` sees `foo="a` and `b"` where the kernel saw one word, and expands `*` against the working directory, which for PID 1 is `/` of the initramfs; the upstream script carries `# shellcheck disable=SC2013` on exactly that loop, so the choice is deliberate and it is safe only because command lines rarely contain whitespace inside quotes or glob characters.
Native zsh splits `$(...)` but does not pathname expand its result, and `zsh --emulate sh` does, which the lab asserts per family; see [[Field-Splitting-and-IFS]], [[Pathname-Expansion]] and [[Command-Substitution]].
`.` (source) is a special built-in whose failure aborts a non-interactive shell, and its `file` argument is searched along `PATH` when it has no slash (`(POSIX.1-2024 XCU 2.15, dot)`), which is why the scripts write `. /conf/arch.conf`; see [[Special-Built-ins-versus-Utilities]].
`local` is not a POSIX utility (it sits in the "results are unspecified" table, `(POSIX.1-2024 XCU 2.9.1.4)`), yet `scripts/functions` uses it freely, so those scripts require an ash-family or dash shell; macOS ksh93u+ 2012 answers `local: not found` (measured), and ksh93u+m 1.0.10 has no `local` either (measured in the shell matrix).

### Inspecting and testing an initramfs

On Debian, `lsinitramfs [-l] IMAGE` lists and `unmkinitramfs [--list] IMAGE DIR` unpacks all segments (`(initramfs-tools lsinitramfs)`); dracut ships `lsinitrd` and `dracut-cpio`; for a single compressed segment, `zcat IMAGE | cpio -idm` works, for a concatenated image it extracts only the first segment (measured, macOS cpio).
The running system shows its initramfs history in `/proc/self/mountinfo` (`rootfs` on kernels before 7.0), and with `retain_initrd` the original buffer is `/sys/firmware/initrd`.
To debug the boot script without hardware, boot the real kernel under QEMU with the image as `-initrd`, `rdinit=/bin/sh` to skip the script, `break=` or `rd.break=` to stop between stages, and the `debug` or `rd.debug` switches.
The lab includes a shell-only archive writer and reader so that this loop needs no `cpio` binary; the archive it writes was accepted by a real 6.18 kernel (below).

Measured boot, so the claims above are not only read from source (QEMU 11.1.3, `aarch64` `virt`, HVF, Alpine `6.18.60-0-virt` kernel and BusyBox 1.37.0-r31 static, 2026-11-28; the 1 116 408-byte BusyBox plus a 567-byte `/init` were packed by the lab's `cpio-newc.sh`, gzipped to 659 345 bytes):

```text
[    0.063848] Unpacking initramfs...
[    0.080135] Freeing initrd memory: 640K
[    0.101985] Freeing unused kernel memory: 2048K
[    0.102002] Run /init as init process
== kernel: 6.18.60-0-virt
== root fs type: tmpfs
1 1 0:2 / / rw - rootfs rootfs rw,size=237040k,nr_inodes=59260,inode64
== comm of pid 1: init
```

A second image was an early plain cpio (`/early-marker`), eight NUL bytes, then the gzip main archive; the kernel unpacked both (`files at /: bin dev early-marker init proc root sys`) and with `retain_initrd` the whole 659 480-byte buffer appeared as `/sys/firmware/initrd`.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| newc header | 110 bytes: 6-byte magic plus 13 fields of 8 hex digits | `CPIO_HDRLEN` in `init/initramfs_internal.h`, buffer-format.rst (linux v7.4-rc4, as of 2026-11) |
| Member alignment | header plus name padded to 4, data padded to 4; `N_ALIGN(len) = ((len + 1) & ~3) + 2` | `init/initramfs.c` (v7.4-rc4); lab test 2 checks the data offset for name lengths 1 to 8 |
| Field width | 8 hex digits, so one member's data is below 4 GiB (derived); `mtime` "breaks in y2106" | `parse_header` comment in `init/initramfs.c` |
| Longest member name | `PATH_MAX`; longer names are skipped silently | `do_header` in `init/initramfs.c` |
| Empty built-in initramfs | 134 bytes on x86 (a 2005-era figure, not re-measured) | ramfs-rootfs-initramfs.rst |
| Lab archive for the 4-entry manifest | 624 bytes: 116 + 136 + 128 + 120 + 124 | lab test 1 |
| Init arguments and environment strings kept | 32 each by default (128 on UML); more panics | `CONFIG_INIT_ENV_ARG_LIMIT` in `init/Kconfig`, `start_kernel` panic text in `init/main.c` |
| Kernel command line size | 2048 bytes on x86 and arm64 | `COMMAND_LINE_SIZE` in the arch `setup.h` headers |
| Root wait | `rootwait` waits forever, `rootwait=N` seconds; `rootdelay=N` sleeps first | `init/do_mounts.c`, kernel-parameters.txt |
| initramfs-tools root wait | `max(30, rootdelay)` seconds of 1-second polls | `local_device_setup` in `scripts/local` |
| dracut root wait | `rd.retry` default 180 s (`RDRETRY * 2` loops of 0.5 s); `rd.timeout` 0 means forever; mount loop gives up after 20 tries | dracut.cmdline.7, `init.sh` |
| Legacy initrd | deprecated, kernel message says removal in January 2027 | `initrd_load` in `init/do_mounts_initrd.c` (as of 2026-11) |
| Unpack plus free, QEMU 6.18 | `Unpacking initramfs...` at 0.063848 s, `Freeing initrd memory: 640K` at 0.080135 s for a 659 345-byte gzip of 1.1 MB (about 16 ms between the messages, a bound only because the unpack overlaps other init work) | measured here, one VM, one run, not a benchmark |
| Boot to `/init` | `Run /init as init process` at 0.098 to 0.102 s in three runs | measured here, same VM |
| rootfs size under `-m 512` | `size=237040k,nr_inodes=59260` | measured here |
| `Attempted to kill init` exit code | `exitcode=0x00000200` for a script that exits with status 2 | measured here, BusyBox 1.37.0 ash |

## Portability

The rows are shells; the columns are the three behaviours of the init script's shell that matter most.
"Measured here" means this machine's shells (bash 5.3.15 and 3.2.57, dash 0.5.13.5, zsh 5.9.2, macOS ksh93u+ 2012-08-01) and the lab's `lab_shell_family` arms; cells that cite a standard or a source are marked, and cells for shells not on this machine were measured in the shell matrix's Alpine and Debian images with a direct probe (2026-11-28; BusyBox 1.37.0 ash, dash 0.5.12, mksh R59, yash, posh 0.14.1, ksh93u+m 1.0.10).

| Shell | Result of `$(...)` is pathname expanded | `.` of a missing file in a non-interactive shell | `local` keyword |
|---|---|---|---|
| POSIX sh | yes, unless `set -f` (POSIX.1-2024 XCU 2.6.6) | shell aborts (POSIX.1-2024 XCU 2.15, dot) | unspecified (XCU 2.9.1.4 table) |
| macOS bash 3.2 as `sh` | yes (measured here) | aborts, POSIX mode (measured here) | yes (measured here, bash 3.2.57 as `sh`) |
| bash 5.3 | yes (measured here) | continues unless `--posix` or invoked as `sh` (measured here) | yes (measured here) |
| zsh native | no: split but not globbed (measured here) | continues (measured here) | yes (measured here) |
| `zsh --emulate sh` | yes (measured here) | aborts (measured here) | yes (measured here) |
| dash | yes (measured here, 0.5.13.5, and in the Debian image, 0.5.12) | aborts, exit status 2 (measured here and in the Debian image) | yes (measured here and in the Debian image) |
| ksh93 | yes (measured here, ksh93u+ 2012, and in the shell matrix, ksh93u+m 1.0.10) | aborts (measured here, and exit status 1 for ksh93u+m 1.0.10 in the shell matrix) | no: `local: not found` (measured here, ksh93u+ 2012); also absent in ksh93u+m 1.0.10 (measured in the shell matrix) |
| mksh, yash, posh | yes (measured in the shell matrix) | aborts, exit status 1 (measured in the shell matrix) | yes, function-scoped (measured in the shell matrix) |
| BusyBox ash | yes (measured in the shell matrix, Alpine BusyBox 1.37.0) | aborts, exit status 2 (measured in the QEMU boot and in the shell matrix, BusyBox 1.37.0) | yes, function-scoped (measured in the shell matrix), which is what initramfs-tools' `scripts/functions` relies on |

Utilities that the boot machinery depends on differ too.

| Utility | Behaviour | Evidence |
|---|---|---|
| `tsort` | POSIX.1-2024 requires a total order consistent with the pairs, unspecified for unrelated items; a cycle writes a warning and, without `-w`, the standard does not require a failing status; macOS `tsort` prints `tsort: cycle in data` and exits 0 | POSIX `tsort`, measured here |
| `cpio` and `bsdtar` on a concatenated image | list only the first segment | measured here, macOS bsdcpio and bsdtar |
| `switch_root` | util-linux moves `/dev /proc /sys /run` itself and forks the delete; BusyBox does neither, requires PID 1 and `/init`; systemd tries `pivot_root` first | sources cited in the handoff section |
| `run-init` | klibc/BusyBox `switch_root` variant that can drop capabilities (`-d`) and dry-run (`-n`); initramfs-tools uses it, dracut uses `switch_root` | `initramfs-tools init`, BusyBox source |

## Worked example

The [lab](../labs/12-initramfs-and-boot-scripts/) builds a real `newc` archive with the shell, lists it with an independent reader, builds the `ORDER` file the way `mkinitramfs` does, and runs a model of the initramfs-tools `init` against it.
The excerpts are simplified.
The lab files are `cpio-newc.sh`, `cpio-list.sh`, `mkorder.sh`, `kcmdline.sh`, `initsim.sh` and `initramfs.bats`.
The lab uses `tsort` when available.
The Alpine image lacks it, so `mkorder.sh` feeds the same pairs to `order-pairs.awk`, which lists every prerequisite before its dependents and fails on a cycle.
The generated lab fragment forwards arguments as `${1+"$@"}` because posh 0.14.1 raises an unset-parameter error for empty `"$@"` under `set -u`.
The model uses explicit ASCII characters for the case patterns that filter script names and validate numeric boot arguments because posh 0.14.1 mishandles the POSIX bracket classes in these patterns.

The writer emits one header per entry (simplified excerpt of `cpio-newc.sh`):

```sh
# magic, ino, mode, uid, gid, nlink, mtime, filesize, maj, min, rmaj, rmin, namesize, chksum
printf '070701%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X' \
  "$ino" "$mode" 0 0 "$nlink" 0 "$size" 0 0 0 0 "$namesize" 0
printf '%s\000' "$name"
off=$((off + 110 + namesize))
while [ $((off % 4)) -ne 0 ]; do printf '\000'; off=$((off + 1)); done
```

With this manifest (the one lab tests 1, 3 and 4 use, where `init.src` is the 18-byte script `#!/bin/sh` plus `echo hi`):

```text
dir /bin 755
file /init 755 init.src
slink /bin/sh busybox
file /one 644 one
```

the reader lists the archive, then a gzip segment after a NUL gap, the layout `mkinitramfs` produces (lab tests 3 and 4):

```text
== cpio at 0
d 755 0 /bin
f 755 18 /init
l 777 7 /bin/sh -> busybox
f 644 1 /one
== trailer at 500
== gzip at 628
== cpio at 0
d 755 0 /etc
f 600 1 /etc/x
== trailer at 240
```

The kernel's command line rules differ from the shell's, and the lab shows both on one input (tests 9 and 11):

```text
$ kcmdline.sh 'quiet foo="a b" "bar=1 2" x= =y root=UUID=1234 foo="a b"c'
quiet
foo=a b
bar=1 2
x=
=y
root=UUID=1234
foo=a b"c
```

and a shell `for w in $(printf "%s\n" "$cmdline")` over `quiet foo="a b" x` counts 4 words where the kernel has 3.

The `init` model runs the stages through the `ORDER` files; a `udev` script and a `blacklist` script that lists `udev` as a prerequisite, with `quiet root=/dev/sda1 rootfstype=ext4,tmpfs rootdelay=5`, give (test 15, where `<tree>` is the absolute path of the unpacked tree):

```text
stage: init-top
script: udev
script: blacklist
stage: init-premount
stage: local-top
stage: local-premount
mountroot: /dev/sda1 type=ext4 flags=-o ro ro=y delay=5
stage: local-bottom
stage: init-bottom
exec: run-init <tree>/root /sbin/init
```

Note that `tmpfs` was removed from `rootfstype` by `list_filter_out`, because the kernel reads `rootfstype=` containing `tmpfs` as a choice for the initramfs itself, not for the root.
A child script cannot change `init`, but writing `init=/bin/other` to `conf/param.conf` does, and the final line becomes `exec: run-init <tree>/root /bin/other` (test 16); `break=premount,bottom` prints `break: premount` and `break: bottom`, and with `panic=5` the same stop becomes `panic: reboot-after 5` and exit status 3 (test 17).

## Pitfalls

> [!warning] An `/init` that exits is a kernel panic
> Trigger: any path that ends the PID 1 script, a failed special built-in such as `. /conf/arch.conf`, a `set -e` abort, or running `switch_root` as a child so the script falls off its end.
> Symptom: `Kernel panic - not syncing: Attempted to kill init! exitcode=0x00000200` (measured with BusyBox ash and a missing `.` file; `(linux v7.4-rc4 kernel/exit.c, do_exit)`).
> Fix: end every path in `exec`, guard sourced files with `[ -r file ] && . file` or ensure the build verifies them, and keep an emergency shell loop as the last resort, as dracut does with `trap ... 0` and `emergency_shell`.

> [!warning] The interpreter is missing, and the log blames `/init`
> Trigger: `#!/bin/bash` or `#!/usr/bin/env python3` in an archive that does not contain that interpreter.
> Symptom: `Failed to execute /init (error -2)`, then silent attempts at `/sbin/init`, `/etc/init`, `/bin/init`, then `Run /bin/sh as init process` and a prompt, or `No working init found` (measured with an `/init` using `#!/bin/bash`; `(linux v7.4-rc4 init/main.c, kernel_init)`).
> Fix: `lsinitramfs`/the lab reader to list the image, check the shebang target and its shared libraries with `ldd`, prefer a static BusyBox or klibc `sh`, and note that `ENOENT` here is the interpreter, not `/init`.

> [!warning] `rdinit=` pointing at nothing silently becomes a root-device boot
> Trigger: a typo in `rdinit=`, or an image built without `/init`.
> Symptom: `check access for rdinit=/nonexistent failed: -2, ignoring`, then `Kernel panic - not syncing: VFS: Unable to mount root fs on "" or unknown-block(0,0)` when there is no `root=` (measured).
> Fix: read the line above the panic, not the panic; the initramfs was unpacked but never entered.

> [!warning] `for x in $(cat /proc/cmdline)` is not the kernel's tokenizer
> Trigger: a quoted value with a space such as `foo="a b"`, or a word containing `*`, `?` or `[`.
> Symptom: the script sees `foo="a` and `b"`, and a word like `b*` is replaced by matching file names of `/` in every shell except native zsh (lab tests 9, 11, 22; `(POSIX.1-2024 XCU 2.6.5 and 2.6.6)`).
> Fix: `set -f` around the loop, `case` patterns that tolerate the stray quote, and treat anything needing real quoting as unsupported; the kernel already exports `name=value` words to init's environment correctly (measured).

> [!warning] `pivot_root` from the initramfs on a pre-7.0 kernel
> Trigger: copying a container-style `pivot_root . oldroot` into an `/init`.
> Symptom: `pivot_root: : Invalid argument`, exit status 1 (measured on 6.18.60; `(man7 pivot_root(2))`: the initial ramfs cannot be pivoted).
> Fix: use `switch_root` or `run-init`, or `exec` a systemd that does `pivot_root` and falls back to `MS_MOVE`; on 7.x kernels with `nullfs`, `pivot_root(".", ".")` plus `umount2(".", MNT_DETACH)` works.

> [!warning] `switch_root` refuses or deletes the wrong thing
> Trigger: running BusyBox `switch_root` without `exec` (not PID 1), from a `rdinit=/bin/sh` debug session (no `/init` file), or with a new root that is not a mount point.
> Symptom: usage text, `'/init' is not a regular file`, `root filesystem is not ramfs/tmpfs`, or `error moving root`; util-linux instead warns `old root filesystem is not an initramfs` and skips the delete (`(busybox util-linux/switch_root.c)`, `(util-linux sys-utils/switch_root.c)`).
> Fix: `exec switch_root /root /sbin/init`, mount the new root on a directory of its own first, and test the call with `run-init -n`.

> [!warning] The archive has the files but not the directories
> Trigger: building the list with `find -depth`, or a manifest that lists `/etc/x` before `/etc`.
> Symptom: the file is simply absent in the booted system, with no kernel message, because `filp_open` fails and the member is skipped (`(linux v7.4-rc4 init/initramfs.c, do_name)`, `(linux Documentation/filesystems/ramfs-rootfs-initramfs.rst)`).
> Fix: emit parents first, as `add_directories` in `mkinitramfs` does, and list the result with the reader before booting.

> [!warning] A concatenated image looks like one small archive
> Trigger: `cpio -t` or `bsdtar -tf` on an image with an early microcode archive in front.
> Symptom: only the early segment is listed (measured: `/early-marker` only), so a missing file is wrongly blamed on the build.
> Fix: use `lsinitramfs`, `unmkinitramfs` or `lsinitrd`, or walk segments as the lab's `cpio-list.sh` does.

> [!warning] Boot scripts that silently never run
> Trigger: a hook with a bad name, no exec bit, or a syntax error, or an edit that is not followed by an image rebuild.
> Symptom: the stage runs without the script and no error, because `mkinitramfs` filters names, exec bits and `sh -n` and freezes the order in `ORDER` (`(initramfs-tools hook-functions, set_initlist)`; lab test 13).
> Fix: `VERBOSE`/`mkinitramfs -v`, and `lsinitramfs | grep scripts/` after every change.

> [!warning] The debug shell is a root shell
> Trigger: `panic()` or `break=` with physical or console access and no `panic=` set.
> Symptom: an interactive `(initramfs)` shell with the unlocked disk, the real incident being CVE-2016-4484, where the Debian cryptsetup initramfs scripts dropped to a root shell after repeated failed passphrase attempts (the advisory's headline is "Enter 93 times to shell": 93 password trials on x86, about 70 seconds of holding Enter; NVD lists cryptsetup 2:1.7.3-2 and earlier; `(NVD CVE-2016-4484)`, `(hmarco.org advisory)`).
> Fix: `panic=N` (documented as disabling the debug shell), a protected bootloader, and verification that `break=` and `rd.break` need command line control.

## Security and robustness

The initramfs runs before any root filesystem policy exists, so it is the first code that touches secrets and the least audited.
Confidentiality: the image can contain keys, and `initramfs.conf` has a `UMASK` setting to stop the generated file disclosing them (`(initramfs-tools initramfs.conf.5)`); the kernel applies the archive's own modes with `chmod`, so what ends up readable at runtime is what the archive says.
Integrity: nothing in the unpack path authenticates the image, so the guarantees come from the layers around it (a signed bootloader and kernel, a locked command line), and the command line itself is trusted input: unknown `name=value` words become init's environment and `init=` replaces the first program run as root.
Shell hazards in the scripts themselves: unquoted expansions such as `${ROOTFLAGS}` and `${roflag}` in the `mount` line need splitting on purpose, the `get_fstype` helper `eval`s the output of an external tool, and `ROOT` is parsed by `case` globs, so any `root=` value is shell data in a root process; keep such code short and review each unquoted expansion.
Robustness: the boot must terminate in a state a human can leave, so bound every wait (`rootwait=`, `rd.retry`, `rootdelay`), never `exit`, validate the new root before the point of no return (`run-init -n`), and prefer one `exec` at the end so that a failure is still inside the shell and can print a diagnosis.
Memory: the compressed buffer is freed after the unpack, but the unpacked tree lives in RAM until `switch_root` deletes it, so a 100 MB initramfs costs 100 MB on a small board until the handoff (measured sizes above; a tmpfs-backed `rootfs` is mounted without `SB_KERNMOUNT`, so it gets the tmpfs default cap of half of RAM unless `initramfs_options=` sets `size=`, while a ramfs-backed one has no cap; `(linux mm/shmem.c, shmem_default_max_blocks and shmem_fill_super)`, `(linux fs/namespace.c, init_mount_tree)`, read at v6.18).

## The principal's view

The decision is how much of boot lives in a shell script inside a RAM image that cannot be debugged after it has run.
The default answer is: use the distribution's generator (`initramfs-tools`, `dracut`, `mkinitcpio`) and configure it, because it encodes years of device-wait and storage-stack corner cases, and keep your own content to small hooks.
Where you control the hardware, the best initramfs is none: built-in drivers, `root=` with `rootwait`, and a read-only root, which removes the entire class of problems above and the unsigned-image trust problem; the kernel itself documents that complicated root discovery (RAID, network, encryption) is policy that belongs in early userspace, so this trade only works for fixed hardware (`(linux Documentation/filesystems/ramfs-rootfs-initramfs.rst, Future directions)`).
Where you need an initramfs, keep `/init` to bring-up: mount, wait with a bound, mount root, `exec`; anything with retries, parsing or state belongs in a static binary you can test (Go, Rust or C, linked statically) or in systemd units inside the initrd, with `rd.break` hooks as the escape hatch.
The downside of the shell is exactly its flexibility: no types, `set -e` that cannot be used in PID 1, word splitting on kernel input, and a single `exit` that is a kernel panic.
The downside of the alternatives is size and a second toolchain.
Treat `initrd` (the block-device kind) as gone: the kernel warns it will be removed in January 2027, and this note's mechanism is the replacement.
Treat the 7.x `nullfs` change as the end of the `switch_root` era for new designs, not for existing images, which keep working because the move-and-chroot recipe still functions (not measured on 7.x; as of 2026-11).

## Interview questions

> [!question] L5: What does the kernel do between unpacking the initramfs and the first line of `/init`, and what happens if `/init` does not exist?
>
> > [!success]- Answer
> > `kernel_init_freeable` waits for the asynchronous unpack with `wait_for_initramfs()`, opens `/dev/console` from the archive as descriptors 0 to 2, then checks that `rdinit=` (default `/init`) is accessible.
> > If it is not accessible the kernel clears the command and calls `prepare_namespace`, which mounts the device named by `root=` and pivots into it, and a missing root device ends in `VFS: Unable to mount root fs`.
> > If it is accessible, `kernel_init` `execve`s it as PID 1 and there is no fallback to the root-device path.
> >
> > Follow-up: what changes if `/init` exists but its shebang interpreter does not?

> [!question] L5: Why must the last command of an initramfs `/init` be `exec`, and what happens if the script just ends?
>
> > [!success]- Answer
> > The real init must be PID 1, and only `exec` keeps the PID while replacing the program.
> > If the script ends or exits, PID 1 dies and `do_exit` calls `panic("Attempted to kill init! ...")`.
> > BusyBox `switch_root` also checks `getpid() == 1`, so running it as a child fails before it moves anything.
> >
> > Follow-up: what is the exit code shown in the panic for a script that exits with status 2?

> [!question] L5: Predict the output of a boot script that counts the words of `quiet foo="a b" x` with `n=0; for w in $(printf '%s\n' "$cmdline"); do n=$((n+1)); done; echo "$n"`, and say what the kernel gives init for the same command line.
>
> > [!success]- Answer
> > The script prints 4, because command substitution results are field split on blanks (and glob characters would also be expanded unless `set -f`), giving `quiet`, `foo="a`, `b"` and `x`.
> > The kernel tokenizes with `next_arg`, which does not split inside double quotes, so it sees three words and passes `foo=a b` (quotes removed) and `x` to init as environment, with `quiet` consumed by the kernel.
> > `/proc/cmdline` still shows the raw string, quotes included.
> >
> > Follow-up: in which shell does the glob part not happen, and why?

> [!question] L6: Explain how initramfs-tools orders the scripts in a stage directory and why a script's variable assignment does not reach `init`.
>
> > [!success]- Answer
> > Each script prints its prerequisites when called with `prereqs`, and `mkinitramfs` turns those into `p x` pairs plus `x x` presence pairs, sorts them with `tsort`, and writes the order as a shell fragment `ORDER` that `run_scripts` sources.
> > The scripts are executed, not sourced, so an assignment dies with the child process.
> > The mechanism the project provides is `/conf/param.conf`, which the generated `ORDER` sources after every script, so a script writes `init=/bin/other` there.
> >
> > Follow-up: what happens to a script whose name contains a space, and how would you find out it was dropped?

> [!question] L6: Debug this script, the whole `/init` of a custom BusyBox initramfs on a machine that panics at the end.
> ```
> #!/bin/sh
> mount -t proc proc /proc
> mount -t devtmpfs devtmpfs /dev
> mkdir /newroot
> mount /dev/vda1 /newroot
> switch_root /newroot /sbin/init
> ```
>
> > [!success]- Answer
> > `switch_root` runs as a child, so BusyBox refuses because it is not PID 1, and when the script then ends PID 1 exits and the kernel panics; it needs `exec switch_root /newroot /sbin/init`.
> > The device may not exist yet, so the `mount` needs a bounded wait (poll for `/dev/vda1`, or `rootwait` logic), and the script has no console redirect, so a failure prints nowhere.
> > `/proc` and `/dev` are not moved by BusyBox `switch_root`, so move them (`mount --move`) or let the real init remount them, and a failing step should drop to a shell rather than fall through.
> >
> > Follow-up: how would you validate the new root before the point of no return?

> [!question] L6: Why does `pivot_root . oldroot` work in your container but fail in the initramfs with `Invalid argument`, and what do you use instead?
>
> > [!success]- Answer
> > Before the 7.0 `nullfs` change the initramfs `rootfs` was the root of the mount tree and could not be moved or unmounted, and `pivot_root` returns `EINVAL` when the current root is on it.
> > The workaround is to overmount `/` with the new root (`mount --move`), `chroot`, and delete the old contents, which is what `switch_root` and `run-init` do.
> > On kernels with `nullfs`, `pivot_root(".", ".")` followed by `umount2(".", MNT_DETACH)` works, and systemd tries it first.
> >
> > Follow-up: why must the new root be a mount point for either approach?

> [!question] L6: Why does `cpio -t` on a machine's `initrd.img` list only a handful of files although the system boots fine?
>
> > [!success]- Answer
> > The image is several concatenated segments, typically an uncompressed early microcode cpio followed by a compressed main cpio, and a plain `cpio -t` reads one archive and stops at its first `TRAILER!!!` (measured on macOS bsdcpio and bsdtar).
> > The kernel's `unpack_to_rootfs` loops over the whole buffer, skipping NUL padding and detecting each compressed segment by its magic.
> > Use `lsinitramfs`, `unmkinitramfs` or `lsinitrd`, or find the compressed segment's offset and decompress it separately.
> >
> > Follow-up: how would you create an image with the early segment first?

> [!question] L7+: Walk through what `next_arg` does to `foo="a b"c` and why two different consumers of `/proc/cmdline` can disagree about it.
>
> > [!success]- Answer
> > `next_arg` scans the word toggling in-quote on each `"`, so the space inside the quotes does not end the word; the first `=` splits name from value, and because the value begins with a quote it is dropped and, only if the last character of the word is a quote, that one is dropped too.
> > Here the word ends in `c`, so the closing quote stays and the value is `a b"c`, exactly what the lab tokenizer prints.
> > A shell loop, `systemd` and dracut's `dracut-getarg` each reimplement tokenization, and any difference in quote handling means the kernel, the initrd and the real init can see different values for the same word.
> >
> > Follow-up: which of the three is authoritative for what ends up in init's environment?

> [!question] L7+: What must be true of the kernel and the boot configuration to remove the initramfs from a fleet of identical VMs, and what do you lose?
>
> > [!success]- Answer
> > The block driver, the root filesystem driver, and anything the root needs (no encryption, no RAID or LVM, no network root) must be built in, the command line must carry `root=`, `rootfstype=` and `rootwait` (or a bounded `rootwait=N`), and the kernel then runs `prepare_namespace` and `pivot_root`s into the root with no user space in between.
> > You lose the ability to run policy before root: no unlock, no fallback, no device-wait logic, and no `break=` shell, so a failure is a kernel panic or a hang.
> > You gain a smaller attack surface (nothing unsigned to tamper with beyond the kernel and command line) and faster boot, and you must test the exact hardware, because the kernel's built-in path does not retry a missing device unless `rootwait` is set.
> >
> > Follow-up: how do `rootwait` and `rootwait=` differ in a hotplugged-storage cloud environment?

> [!question] L7+: Which failure modes does the dracut `initqueue` loop prevent or create compared with the initramfs-tools `local_device_setup` wait?
>
> > [!success]- Answer
> > dracut runs a loop of hooks gated by `initqueue/finished` conditions, settles udev each pass, escalates to `initqueue/timeout` hooks after two thirds of `rd.retry` (default 180 s, 0.5 s per iteration), and then drops to an emergency shell; this lets several independent devices (LUKS, LVM, RAID, network) converge in any order and degraded RAID be force-started late.
> > initramfs-tools polls for the single root device once a second for `max(30, rootdelay)` seconds, calling `local-block` scripts each round, then offers a panic shell; it is simpler, but stacked storage depends on the `local-top` and `local-block` scripts getting the order right, and the fixed 30-second floor can be too short for slow USB or network disks.
> > Both turn a missing device into an interactive shell, which is a feature on a desk and an outage in an unattended fleet unless `panic=` or `rd.emergency` is set.
> >
> > Follow-up: what does `panic=5` change in the initramfs-tools shell, and what does `rd.shell=0` change in dracut?

## Related

Prerequisites: [[journald]]

Next: [[sysctl-and-proc-sys]]

See also: [[Init-Systems-SysV-and-systemd]], [[systemd-Units-for-Scripts]], [[Kernel-Modules-and-dmesg]], [[System-Calls-and-strace]], [[Namespaces-from-the-Shell-unshare-and-nsenter]], [[Mounts-and-Mount-Namespaces]], [[PID-1-and-Signal-Forwarding]], [[The-exec-Builtin]], [[Field-Splitting-and-IFS]], [[Pathname-Expansion]], [[The-proc-Filesystem]]

## Further reading

- [Ramfs, rootfs and initramfs (Documentation/filesystems/ramfs-rootfs-initramfs.rst)](https://github.com/torvalds/linux/blob/master/Documentation/filesystems/ramfs-rootfs-initramfs.rst) - why rootfs exists, how the kernel runs `/init`, and the `find -depth` warning.
- [initramfs buffer format (Documentation/driver-api/early-userspace/buffer-format.rst)](https://github.com/torvalds/linux/blob/master/Documentation/driver-api/early-userspace/buffer-format.rst) - the exact grammar, header table, padding and hard-link rules the lab implements.
- [init/initramfs.c](https://github.com/torvalds/linux/blob/master/init/initramfs.c) - the unpacker state machine, error strings and `retain_initrd`.
- [init/main.c](https://github.com/torvalds/linux/blob/master/init/main.c) - `kernel_init`, the init candidate order, and how the command line becomes init's argv and environment.
- [lib/cmdline.c](https://github.com/torvalds/linux/blob/master/lib/cmdline.c) - `next_arg`, the kernel's quote-aware tokenizer.
- [Linux commit 7416634fd6f1, "fs: add immutable rootfs"](https://api.github.com/repos/torvalds/linux/commits/7416634fd6f1) - why `pivot_root` now works from the initramfs and what systemd already does.
- [pivot_root(2)](https://man7.org/linux/man-pages/man2/pivot_root.2.html) - the `EINVAL` on the initial ramfs and the `pivot_root(".", ".")` idiom.
- [util-linux switch_root.c](https://github.com/util-linux/util-linux/blob/master/sys-utils/switch_root.c) and [BusyBox switch_root.c](https://github.com/mirror/busybox/blob/master/util-linux/switch_root.c) - the two implementations of the move, chroot and delete recipe and their different guards.
- [initramfs-tools init](https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/init), [scripts/functions](https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/scripts/functions) and [hook-functions](https://salsa.debian.org/kernel-team/initramfs-tools/-/blob/debian/latest/hook-functions) - a real production `/init`, `panic`, `maybe_break` and the `ORDER` generation.
- [dracut init.sh](https://github.com/dracut-ng/dracut-ng/blob/main/modules.d/80base/init.sh) and [dracut.cmdline(7)](https://github.com/dracut-ng/dracut-ng/blob/main/man/dracut.cmdline.7.adoc) - the hook-and-queue alternative and its `rd.*` switches.
- [systemd INITRD_INTERFACE](https://github.com/systemd/systemd/blob/main/docs/INITRD_INTERFACE.md) - what the initrd must hand to systemd and how systemd behaves inside an initrd.
- [POSIX.1-2024 Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html) - field splitting (2.6.5), pathname expansion (2.6.6) and `.` (2.15) for the rules the boot scripts rely on.
- [CVE-2016-4484 advisory by Marco and Ripoll](http://hmarco.org/bugs/CVE-2016-4484/CVE-2016-4484_cryptsetup_initrd_shell.html) - the initramfs debug shell as an attack surface, with the NVD record `CVE-2016-4484`.
